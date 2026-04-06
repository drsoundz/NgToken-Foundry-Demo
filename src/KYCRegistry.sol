// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

contract KYCRegistry is AccessControl {
    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITIONS
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant VERIFIER_ROLE = keccak256("VERIFIER_ROLE"); 
    bytes32 public constant RECORDER_ROLE = keccak256("RECORDER_ROLE");

    /*//////////////////////////////////////////////////////////////
                            STRUCTS
    //////////////////////////////////////////////////////////////*/
    struct KYCRecord {
        address wallet;
        uint8 tier; // verification tier (1, 2, 3)
        bytes32 dataHash; // Hash of kyc Data (name + id)
        uint256 verifiedAt; // Timestamp of verification
        address verifiedBy; // Verifier's address
        bool active; // can be suspended/reactivated
        string suspensionReason; // reason for suspension if applicable
    }

    struct TransactionLimits {
        uint256 dailyDepositAmount;     //Today's deposit
        uint256 dailyWithdrawalAmount;  //Today's withdrawal
        uint256 monthlyAmount;          //This month's total transaction amount
        uint256 lastDepositTime;     // Timestamp of last deposit (for daily limit reset)
        uint256 lastWithdrawalTime;  // Timestamp of last withdrawal (for daily limit reset)
        uint256 dayStart;         // Timestamp of the start of the current day (for daily limit reset)
        uint256 monthStart;       // Timestamp of the start of the current month (for monthly limit reset)
    }

    struct TierConfig{
        uint256 dailyDepositLimit;
        uint256 dailyWithdrawalLimit;
        uint256 monthlyLimit;
        uint256 singleTxLimit;
        uint256 minTimeBetweenTx; // antispam
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    mapping(address => KYCRecord) public kycRecords;
    mapping(address => TransactionLimits) public txLimits;
    mapping(uint8 => TierConfig) public tierConfigs; // Configurations for each KYC tier    
    mapping(uint8 => uint256) public usersPerTier; // Count of users in each tier
    uint256 public totalVerifiedUsers;

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/
    event UserVerified(address indexed wallet, uint8 tier, bytes32 dataHash, address indexed verifier, uint256 timestamp);
    event TierUpgraded(address indexed wallet, uint8 oldTier, uint8 newTier, uint256 timestamp);
    event UserSuspended(address indexed wallet, string reason, uint256 timestamp);
    event UserReactivated(address indexed wallet, uint256 timestamp);
    event TransactionRecorded(address indexed wallet, uint256 amount, bool isDeposit, uint256 timestamp);
    event TierConfigUpdated(uint8 tier, uint256 dailyDepositLimit, uint256 dailyWithdrawalLimit, uint256 monthlyLimit, uint256 singleTxLimit);

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor(address _admin) {
        require(_admin != address(0), "KYCRegistry: admin address cannot be zero");
        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(VERIFIER_ROLE, _admin);

        // set default tier configurations (in wei)
        _setTierConfig(1, 50000 * 1e18, 50000 * 1e18, 500000 * 1e18, 50000 * 1e18, 1 minutes); // Tier 1: basic KYC
        _setTierConfig(2, 500000 * 1e18, 500000 * 1e18, 5000000 * 1e18, 500000 * 1e18, 1 minutes); // Tier 2: enhanced KYC
        _setTierConfig(3, 5000000 * 1e18, 5000000 * 1e18, 50000000 * 1e18, 5000000 * 1e18, 1 minutes); // Tier 3: comprehensive KYC
    }

    /*//////////////////////////////////////////////////////////////
                        VERIFICATION FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice Verifies a user's KYC and assigns them a tier
     * @param wallet The user's wallet address
     * @param tier The KYC tier to assign (1, 2, or 3)
     * @param dataHash Hash of the user's KYC data (e.g. name + ID)
     */
    function verifyUser(address wallet, uint8 tier, bytes32 dataHash) external onlyRole(VERIFIER_ROLE) {
        require(wallet != address(0), "KYCRegistry: wallet address cannot be zero");
        require(tier >= 1 && tier <= 3, "KYCRegistry: invalid tier");
        require(dataHash != bytes32(0), "KYCRegistry: data hash cannot be zero");

        kycRecords[wallet] = KYCRecord({
            wallet: wallet,
            tier: tier,
            dataHash: dataHash,
            verifiedAt: block.timestamp,
            verifiedBy: msg.sender,
            active: true,
            suspensionReason: ""
        });

        txLimits[wallet] = TransactionLimits({
            dailyDepositAmount: 0,
            dailyWithdrawalAmount: 0,
            monthlyAmount: 0,
            lastDepositTime: 0,
            lastWithdrawalTime: 0,
            dayStart: block.timestamp,
            monthStart: block.timestamp
        });

        totalVerifiedUsers++;
        usersPerTier[tier]++;
        emit UserVerified(wallet, tier, dataHash, msg.sender, block.timestamp);
    }

    function upgradeTier(address wallet, uint8 newTier, bytes32 newDataHash) external onlyRole(VERIFIER_ROLE) {
        KYCRecord storage record = kycRecords[wallet];
        require(record.wallet != address(0), "KYCRegistry: user not found");
        require(record.active, "KYCRegistry: user is suspended");
        require(newTier > record.tier, "KYCRegistry: new tier must be higher than current tier");

        uint8 oldTier = record.tier;
        record.tier = newTier;
        record.dataHash = newDataHash;
        record.verifiedAt = block.timestamp;
        record.verifiedBy = msg.sender;


        usersPerTier[oldTier]--;
        usersPerTier[newTier]++;
        emit TierUpgraded(wallet, oldTier, newTier, block.timestamp);
    }

    function suspendUser(address wallet, string calldata reason) external onlyRole(VERIFIER_ROLE) {
        KYCRecord storage record = kycRecords[wallet];
        require(record.wallet != address(0), "KYCRegistry: user not found");
        require(record.active, "KYCRegistry: user is already suspended");

        record.active = false;
        record.suspensionReason = reason;
        emit UserSuspended(wallet, reason, block.timestamp);
    }

    function reactivateUser(address wallet) external onlyRole(VERIFIER_ROLE) {
        KYCRecord storage record = kycRecords[wallet];
        require(record.wallet != address(0), "KYCRegistry: user not found");
        require(!record.active, "KYCRegistry: user is not suspended");

        record.active = true;
        record.suspensionReason = "";
        emit UserReactivated(wallet, block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                        LIMIT CHECKING FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function checkDepositLimit(address wallet, uint256 amount)
        external
        view
        returns (bool allowed)
    {
        KYCRecord memory record = kycRecords[wallet];
        if (!record.active) return false;
        
        TierConfig memory config = tierConfigs[record.tier];
        TransactionLimits memory limits = txLimits[wallet];
        
        // Check single transaction limit
        if (amount > config.singleTxLimit) return false;
        
        // Reset counters if new day/month
        (uint256 dailyDeposit, uint256 monthlyTotal) = _getAdjustedLimits(wallet, true);
        
        // Check daily deposit limit
        if (dailyDeposit + amount > config.dailyDepositLimit) return false;
        
        // Check monthly total limit
        if (monthlyTotal + amount > config.monthlyLimit) return false;
        
        // Check time between transactions
        if (block.timestamp < limits.lastDepositTime + config.minTimeBetweenTx) {
            return false;
        }
        
        return true;
    }

    function checkWithdrawalLimit(address wallet, uint256 amount)
        external
        view
        returns (bool allowed)
    {
        KYCRecord memory record = kycRecords[wallet];
        if (!record.active) return false;
        
        TierConfig memory config = tierConfigs[record.tier];
        TransactionLimits memory limits = txLimits[wallet];
        
        // Check single transaction limit
        if (amount > config.singleTxLimit) return false;
        
        // Reset counters if new day/month
        (uint256 dailyWithdrawal, uint256 monthlyTotal) = _getAdjustedLimits(wallet, false);
        
        // Check daily withdrawal limit
        if (dailyWithdrawal + amount > config.dailyWithdrawalLimit) return false;
        
        // Check monthly total limit
        if (monthlyTotal + amount > config.monthlyLimit) return false;
        
        // Check time between transactions
        if (block.timestamp < limits.lastWithdrawalTime + config.minTimeBetweenTx) {
            return false;
        }
        
        return true;
    }

    function recordDeposit(address wallet, uint256 amount) external onlyRole(RECORDER_ROLE) {
        TransactionLimits storage limits = txLimits[wallet];
        limits.dailyDepositAmount += amount;
        limits.monthlyAmount += amount;
        limits.lastDepositTime = block.timestamp;
        emit TransactionRecorded(wallet, amount, true, block.timestamp);
    }

    function recordWithdrawal(address wallet, uint256 amount) external onlyRole(RECORDER_ROLE) {
        TransactionLimits storage limits = txLimits[wallet];
        limits.dailyWithdrawalAmount += amount;
        limits.monthlyAmount += amount;
        limits.lastWithdrawalTime = block.timestamp;
        emit TransactionRecorded(wallet, amount, false, block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                        ADMIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function setTierConfig(
        uint8 tier,
        uint256 dailyDepositLimit,
        uint256 dailyWithdrawalLimit,
        uint256 monthlyLimit,
        uint256 singleTxLimit,
        uint256 minTimeBetweenTx
    )
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        _setTierConfig(
            tier,
            dailyDepositLimit,
            dailyWithdrawalLimit,
            monthlyLimit,
            singleTxLimit,
            minTimeBetweenTx
        );
    }

    /*//////////////////////////////////////////////////////////////
                        INTERNAL HELPERS
    //////////////////////////////////////////////////////////////*/
    function _setTierConfig(uint8 tier, uint256 dailyDepositLimit, uint256 dailyWithdrawalLimit, uint256 monthlyLimit, uint256 singleTxLimit, uint256 minTimeBetweenTx) internal {
        tierConfigs[tier] = TierConfig({
            dailyDepositLimit: dailyDepositLimit,
            dailyWithdrawalLimit: dailyWithdrawalLimit,
            monthlyLimit: monthlyLimit,
            singleTxLimit: singleTxLimit,
            minTimeBetweenTx: minTimeBetweenTx
        });
        emit TierConfigUpdated(tier, dailyDepositLimit, dailyWithdrawalLimit, monthlyLimit, singleTxLimit);
    }

    function _getAdjustedLimits(address wallet, bool isDeposit) internal view returns (uint256 dailyAmount, uint256 monthlyTotal) {
        TransactionLimits memory limits = txLimits[wallet];

        // Reset daily limits if a new day has started
        if (block.timestamp >= limits.dayStart + 1 days) {
            dailyAmount = 0;
        } else {
            dailyAmount = isDeposit ? limits.dailyDepositAmount : limits.dailyWithdrawalAmount;
        }

        // Reset monthly limits if a new month has started
        if (block.timestamp >= limits.monthStart + 30 days) {
            monthlyTotal = 0;
        } else {
            monthlyTotal = limits.monthlyAmount;
        }
    }

    function _getCurrentUsage(address wallet)
        internal
        view
        returns (uint256 dailyDeposit, uint256 dailyWithdrawal, uint256 monthly)
    {
        TransactionLimits memory limits = txLimits[wallet];
        
        // Check if new day
        if (block.timestamp >= limits.dayStart + 1 days) {
            dailyDeposit = 0;
            dailyWithdrawal = 0;
        } else {
            dailyDeposit = limits.dailyDepositAmount;
            dailyWithdrawal = limits.dailyWithdrawalAmount;
        }
        
        // Check if new month
        if (block.timestamp >= limits.monthStart + 30 days) {
            monthly = 0;
        } else {
            monthly = limits.monthlyAmount;
        }
    }

    /*//////////////////////////////////////////////////////////////
                        VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    function isVerified(address wallet) external view returns (bool) {
        return kycRecords[wallet].active;
    }
    
    function getUserTier(address wallet) external view returns (uint8) {
        return kycRecords[wallet].tier;
    }
    
    function getUserLimits(address wallet)
        external
        view
        returns (
            uint256 dailyDepositRemaining,
            uint256 dailyWithdrawalRemaining,
            uint256 monthlyRemaining,
            uint256 singleTxLimit
        )
    {
        KYCRecord memory record = kycRecords[wallet];
        if (!record.active) return (0, 0, 0, 0);
        
        TierConfig memory config = tierConfigs[record.tier];
        (uint256 dailyDeposit, uint256 dailyWithdrawal, uint256 monthly) = 
            _getCurrentUsage(wallet);
        
        dailyDepositRemaining = config.dailyDepositLimit > dailyDeposit 
            ? config.dailyDepositLimit - dailyDeposit 
            : 0;
            
        dailyWithdrawalRemaining = config.dailyWithdrawalLimit > dailyWithdrawal
            ? config.dailyWithdrawalLimit - dailyWithdrawal
            : 0;
            
        monthlyRemaining = config.monthlyLimit > monthly
            ? config.monthlyLimit - monthly
            : 0;
            
        singleTxLimit = config.singleTxLimit;
    }
}