//SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {INgToken} from "./interfaces/INgToken.sol";
// import {IKYCRegistry} from "./interfaces/IKYCRegistry.sol";
// import {KYCRegistry} from "./KYCRegistry.sol";

/**
 * @title BankBridge
 * @notice Bridges Nigerian Naira banking with Naira stablecoins on the blockchain. It allows users to deposit and withdraw Naira, while maintaining a 1:1 peg with the stablecoin.
 * @dev Manages deposit requests, withdraw request and oracle confirmations.
 * 
 * Deposit Flow:
 * !. user calls requestDeposit(amount) -> contract generates a unique deposit ID
 * 2. User sends the specified amount of Naira to the bank account associated with the deposit ID
 * 3. Oracle detects bank transaction -> verifies it matches the deposit request -> verifies amount matches
 * 4. Oracle calls confirmDeposit(referenceId, txHash, amount) -> contract mints equivalent NGT to the user -> marks deeposit as completed
 * 
 * Withdraw Flow:
 * 1. User approves BankBridge to spend NGT
 * 2. User calls requestWithdraw(amount, bankAccount, bankCode) -> contract burns NGT immediately -> creates withdraw request.
 * 3. Oracle detects withdraw request -> initiates bank transfer to user's specified account via payment processor(e.g. Flutterwave/paystack)
 * 4. bank processes transfer
 * 5. Oracle detects successful bank transfer -> calls confirmWithdraw(referenceId, txHash) -> contract marks withdraw as completed
 * 
 * OR if bank transfer fails:
 * 5. Oracle detects failed bank transfer -> calls failWithdraw(referenceId, reason) -> contract refunds NGT to user -> marks withdraw as failed
 */
contract BankBridge is AccessControl, ReentrancyGuard, Pausable {
    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITIONS
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant ORACLE_ROLE = keccak256("ORACLE_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    /*//////////////////////////////////////////////////////////////
                                ENUMS
    //////////////////////////////////////////////////////////////*/
    enum DepositStatus {
        Pending,    // user requested, waiting for bank transfer
        Confirmed,  // Oracle confirmed bank transfer, NGT minted to user
        Cancelled,  // Admin cancelled (user didnt pay)
        Expired     // Timeout (user didnt pay with 24hrs)
    } 

    enum WithdrawStatus {
        Pending,    // User requested, NGT burned,waiting for oracle to process
        Processing, // Oracle is processing the withdraw request
        Completed,  // Withdrawal completed successfully
        Failed,     // Bank transfer failed, NGT refunded to user
        Cancelled   // Admin cancelled
    }

    /*//////////////////////////////////////////////////////////////
                            STRUCTS
    //////////////////////////////////////////////////////////////*/
    struct DepositRequest {
        address user;               // User who initiated the deposit
        uint256 ngnAmount;          // Amount of Naira user wants to deposit(in wei)
        bytes32 depositReference;   // Unique reference for the deposit (could be a UUID or hash of user+timestamp)
        uint256 requestedAt;        // Timestamp when the deposit was requested
        uint256 confirmedAt;        // Timestamp when the deposit was confirmed by the oracle
        DepositStatus status;       // Current status of the deposit request
        bytes32 txHash;             // Bank transaction hash
        uint256 ngtMinted;          // Amount of NGT minted to user
    }

    struct WithdrawalRequest {
        address user;               // User who initiated the withdrawal
        uint256 ngtAmount;          // Amount of NGT burned (in wei)
        uint256 ngnAmount;          // Amount of Naira to be sent to user (in wei)
        string bankAccount;         // User's bank account number for withdrawal
        string bankCode;            // User's bank code for withdrawal (eg. 044 for Access Bank)
        uint256 requestedAt;        // Timestamp when the withdrawal was requested
        uint256 processedAt;        // Timestamp when the withdrawal was processed by the oracle
        WithdrawStatus status;      // Current status of the withdrawal request
        bytes32 txHash;             // Bank transaction hash for the withdrawal
        string failReason;          // Reason for failure if the withdrawal fails
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    mapping (bytes32 => DepositRequest) public deposits;
    mapping (uint256 => WithdrawalRequest) public withdrawals;
    mapping (address => bytes32[]) public userDeposits; // Track deposit IDs by user
    mapping (address => uint256[]) public userWithdrawals; // Track withdrawal IDs by user
    mapping (bytes32 => bool) public bankTxUsed; // Track used bank transaction hashes to prevent double claims

    address public immutable ngtToken; // Address of the NGT token contract
    address public kycRegistry;
    uint256 private depositNonce;
    uint256 public nextWithdrawId;
    uint256 public minDepositAmount;
    uint256 public minWithdrawAmount;
    uint256 public constant DEPOSIT_TIMEOUT = 24 hours;
    uint256 public withdrawalFeeBps;
    address public feeRecipient;

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/
    event DepositRequested(address indexed user, bytes32 indexed depositReference, uint256 ngnAmount, uint256 timestamp);
    event DepositConfirmed(address indexed user, bytes32 indexed depositReference, uint256 ngnAmount, uint256 ngtMinted, bytes32 txHash, uint256 timestamp);
    event DepositCancelled(bytes32 indexed depositReference, string reason, uint256 timestamp);
    event WithdrawRequested(address indexed user, uint256 indexed withdrawId, uint256 ngtAmount, uint256 ngnAmount, string bankAccount, uint256 timestamp);
    event WithdrawProcessed(uint256 indexed withdrawId, bytes32 txHash, uint256 timestamp);
    event WithdrawCompleted(uint256 indexed withdrawId, uint256 timestamp);
    event WithdrawFailed(uint256 indexed withdrawId, string reason, uint256 ngtRefunded, uint256 timestamp);
    event MinimumAmountsUpdated(uint256 minDeposit, uint256 minWithdraw);
    event WithdrawalFeeUpdated(uint256 oldFee, uint256 newFee, address feeRecipient);

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor(address _admin, address _ngToken, uint256 _minDepositAmount, uint256 _minWithdrawAmount){
        require(_admin != address(0), "BankBridge: admin cannot be zero address");
        require(_ngToken != address(0), "BankBridge: NGT token cannot be zero address");
        
        ngtToken = _ngToken;
        minDepositAmount = _minDepositAmount;
        minWithdrawAmount = _minWithdrawAmount;
        withdrawalFeeBps = 20; // Default withdrawal fee of 0.2%
        feeRecipient = _admin; // Default fee recipient is the admin

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(ORACLE_ROLE, _admin);
        _grantRole(OPERATOR_ROLE, _admin);

        depositNonce = 1;
        nextWithdrawId = 1;
    }
    /*//////////////////////////////////////////////////////////////
                        DEPOSIT FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice Request a deposit - generate a unique reference and wait for user to transfer Naira to bank account
     * @param ngnAmount Amount of Naira user wants to deposit (in wei)
     * @return depositReference Unique reference for the deposit request
     */
    function requestDeposit(uint256 ngnAmount) external whenNotPaused nonReentrant returns (bytes32 depositReference) {
        require(ngnAmount >= minDepositAmount, "BankBridge: amount too small");
        // if(kycRegistry != address(0)){
        //     require(IKYCRegistry(kycRegistry).isVerified(msg.sender), "BankBridge: KYC not completed");
        //     require (IKYCRegistry(kycRegistry).getUserTier(msg.sender) >= 1, "BankBridge: insufficient KYC tier");
        // }
        depositReference = _generateReference(msg.sender, ngnAmount);
        deposits[depositReference] = DepositRequest({
            user: msg.sender,
            ngnAmount: ngnAmount,
            depositReference: depositReference,
            requestedAt: block.timestamp,
            confirmedAt: 0,
            status: DepositStatus.Pending,
            txHash: bytes32(0),
            ngtMinted: 0
        });
        userDeposits[msg.sender].push(depositReference);
        emit DepositRequested(msg.sender, depositReference, ngnAmount, block.timestamp);
    }

    /**
     * @notice confirms a deposit after oracle verifies bank transfer, mints NGT to user
     * @param depositReference Unique reference for the deposit request
     * @param txHash Bank transaction hash for the deposit
     * @param actualAmount Amount of Naira actually transferred (in wei)
     */
    function confirmDeposit(bytes32 depositReference, bytes32 txHash, uint256 actualAmount) external onlyRole(ORACLE_ROLE) nonReentrant {
        DepositRequest storage deposit = deposits[depositReference];
        require(deposit.user != address(0), "BankBridge: invalid deposit reference");
        require(deposit.status == DepositStatus.Pending, "BankBridge: invalid deposit reference");
        require(!bankTxUsed[txHash], "BankBridge: bank transaction already used");
        require(actualAmount >= deposit.ngnAmount, "BankBridge: actual amount less than requested"); // Allow for overpayment but not underpayment
        
        deposit.status = DepositStatus.Confirmed;
        deposit.confirmedAt = block.timestamp;
        deposit.txHash = txHash;
        deposit.ngtMinted = actualAmount;
        bankTxUsed[txHash] = true; // Mark this bank transaction hash as used

        // Mint NGT to user 
        INgToken(ngtToken).mint(deposit.user, actualAmount);
        // if(kycRegistry != address(0)){
        //     IKYCRegistry(kycRegistry).recordDeposit(deposit.user, actualAmount); // Upgrade user to tier 1 after first successful deposit
        // }

        emit DepositConfirmed(deposit.user, depositReference, deposit.ngnAmount, actualAmount, txHash, block.timestamp);
    }

    function cancelDeposit(bytes32 depositReference, string calldata reason) external onlyRole(OPERATOR_ROLE) {
        DepositRequest storage deposit = deposits[depositReference];
        require(deposit.user != address(0), "BankBridge: invalid deposit reference");
        require(deposit.status == DepositStatus.Pending, "BankBridge: can only cancel pending deposits");
        
        deposit.status = DepositStatus.Cancelled;
        emit DepositCancelled(depositReference, reason, block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                    WITHDRAWAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice Request a withdrawal - burns NGT and waits for oracle to process bank transfer to user
     * @param ngtAmount Amount of NGT user wants to withdraw (in wei)
     * @param bankAccount User's bank account number for withdrawal
     * @param bankCode User's bank code for withdrawal (eg. 044 for Access Bank)
     * @return withdrawId Unique ID for the withdrawal request
     */
    function requestWithdrawal(uint256 ngtAmount, string calldata bankAccount, string calldata bankCode) external whenNotPaused nonReentrant returns (uint256 withdrawId) {
        require(ngtAmount >= minWithdrawAmount, "BankBridge: amount too small");
        require(bytes(bankAccount).length > 0, "BankBridge: bank account required");
        require(bytes(bankCode).length > 0, "BankBridge: bank code required");

        // if(kycRegistry != address(0)){
        //     require(IKYCRegistry(kycRegistry).isVerified(msg.sender), "BankBridge: KYC not completed");
        //     require (IKYCRegistry(kycRegistry).getUserTier(msg.sender) >= 1, "BankBridge: insufficient KYC tier");
        // }

        uint256 fee = (ngtAmount * withdrawalFeeBps) / 10000;
        uint256 ngnAmount = ngtAmount - fee; // Amount of Naira to send to user after fee

        //come back to this
        INgToken(ngtToken).burnFrom(msg.sender, ngtAmount); // Burn NGT from user
        if(fee > 0){
            INgToken(ngtToken).mint(feeRecipient, fee); // Transfer fee to fee recipient
        }
        withdrawId = nextWithdrawId++;
        withdrawals[withdrawId] = WithdrawalRequest({
            user: msg.sender,
            ngtAmount: ngtAmount,
            ngnAmount: ngnAmount,
            bankAccount: bankAccount,
            bankCode: bankCode,
            requestedAt: block.timestamp,
            processedAt: 0,
            status: WithdrawStatus.Pending,
            txHash: bytes32(0),
            failReason: ""
        });
        userWithdrawals[msg.sender].push(withdrawId);
        emit WithdrawRequested(msg.sender, withdrawId, ngtAmount, ngnAmount, bankAccount, block.timestamp);
    }

    function processWithdrawal(uint256 withdrawId, bytes32 txHash) external onlyRole(ORACLE_ROLE){
        WithdrawalRequest storage withdrawal = withdrawals[withdrawId];
        require(withdrawal.user != address(0), "BankBridge: invalid withdrawal ID");
        require(withdrawal.status == WithdrawStatus.Pending, "BankBridge: invalid withdrawal status");
        require(!bankTxUsed[txHash], "BankBridge: bank transaction already used");

        withdrawal.status = WithdrawStatus.Processing;
        withdrawal.processedAt = block.timestamp;
        withdrawal.txHash = txHash;
        bankTxUsed[txHash] = true; // Mark this bank transaction hash as used

        emit WithdrawProcessed(withdrawId, txHash, block.timestamp);
    }

    function completeWithdrawal(uint256 withdrawId) external onlyRole(ORACLE_ROLE){
        WithdrawalRequest storage withdrawal = withdrawals[withdrawId];
        require(withdrawal.user != address(0), "BankBridge: invalid withdrawal ID");
        require(withdrawal.status == WithdrawStatus.Processing, "BankBridge: invalid withdrawal status");

        withdrawal.status = WithdrawStatus.Completed;
        emit WithdrawCompleted(withdrawId, block.timestamp);
    }

    function failWithdrawal(uint256 withdrawId, string calldata reason) external onlyRole(ORACLE_ROLE){
        WithdrawalRequest storage withdrawal = withdrawals[withdrawId];
        require(withdrawal.user != address(0), "BankBridge: invalid withdrawal ID");
        require(withdrawal.status == WithdrawStatus.Processing, "BankBridge: invalid withdrawal status");

        withdrawal.status = WithdrawStatus.Failed;
        withdrawal.failReason = reason;

        // Refund NGT to user
        INgToken(ngtToken).mint(withdrawal.user, withdrawal.ngtAmount); // Refund NGT to user

        emit WithdrawFailed(withdrawId, reason, withdrawal.ngtAmount, block.timestamp);
    }
    
    /*//////////////////////////////////////////////////////////////
                            HELPER FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function _generateReference(address user, uint256 amount) internal view returns(bytes32){
        bytes32 ref = keccak256(abi.encodePacked("NGT", user, amount, depositNonce, block.timestamp));
        return ref;
    }

    function _generateReferenceFromNonce(uint256 nonce) internal pure returns(bytes32){
        return keccak256(abi.encodePacked("NGT", nonce));
    }

    /*//////////////////////////////////////////////////////////////
                        VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function getDeposit(bytes32 depositReference) external view returns (DepositRequest memory) {
        return deposits[depositReference];
    }

    function getWithdrawal(uint256 withdrawId) external view returns (WithdrawalRequest memory) {
        return withdrawals[withdrawId];
    }

    function getUserDeposits(address user) external view returns (bytes32[] memory) {
        return userDeposits[user];
    }

    function getUserWithdrawals(address user) external view returns (uint256[] memory) {
        return userWithdrawals[user];
    }

    /*//////////////////////////////////////////////////////////////
                        ADMIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function setKYCRegistry(address _kycRegistry) external onlyRole(DEFAULT_ADMIN_ROLE) {
        kycRegistry = _kycRegistry;
    }

    function setMinimumAmounts(uint256 _minDepositAmount, uint256 _minWithdrawAmount) external onlyRole(DEFAULT_ADMIN_ROLE) {
        minDepositAmount = _minDepositAmount;
        minWithdrawAmount = _minWithdrawAmount;
        emit MinimumAmountsUpdated(_minDepositAmount, _minWithdrawAmount);
    }

    function setWithdrawalFee(uint256 _feebps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(_feebps <= 1000, "BankBridge: fee cannot exceed 10%");
        uint256 oldFee = withdrawalFeeBps;
        withdrawalFeeBps = _feebps;
        emit WithdrawalFeeUpdated(oldFee, _feebps, feeRecipient);
    }

    function setFeeRecipient(address _feeRecipient) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(_feeRecipient != address(0), "BankBridge: fee recipient cannot be zero address");
        feeRecipient = _feeRecipient;
    }

    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }
}
