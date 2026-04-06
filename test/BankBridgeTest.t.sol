//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {Test, console} from "forge-std/Test.sol";
import {BankBridge} from "../src/BankBridge.sol";
import {NgToken} from "../src/NgToken.sol";

contract BankBridgeTest is Test {
    BankBridge public bankBridge;
    NgToken public ngToken;

    address public admin = makeAddr("admin");
    address public oracle = makeAddr("oracle");
    address public operator = makeAddr("operator");
    address public user = makeAddr("user");
    address public feeRecipient = makeAddr("feeRecipient");

    uint256 constant MIN_DEPOSIT = 100 * 10**18;
    uint256 constant MIN_WITHDRAW = 100 * 10**18;
    string constant USER_BANK_ACCOUNT = "1234567890";
    string constant USER_BANK_CODE = "044";

    function setUp() public {
        ngToken = new NgToken(admin);

        vm.prank(admin);
        bankBridge = new BankBridge(admin, address(ngToken), MIN_DEPOSIT, MIN_WITHDRAW);

        vm.startPrank(admin);
        bankBridge.grantRole(bankBridge.ORACLE_ROLE(), oracle);
        bankBridge.grantRole(bankBridge.OPERATOR_ROLE(), operator);
        ngToken.grantRole(ngToken.MINTER_ROLE(), address(bankBridge));
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                        CONSTRUCTOR TESTS
    //////////////////////////////////////////////////////////////*/
    function testConstructor() public {
        vm.expectRevert("BankBridge: admin cannot be zero address");
        new BankBridge(address(0), address(ngToken), MIN_DEPOSIT, MIN_WITHDRAW);

        vm.expectRevert("BankBridge: NGT token cannot be zero address");
        new BankBridge(admin, address(0), MIN_DEPOSIT, MIN_WITHDRAW);

        BankBridge newBridge = new BankBridge(admin, address(ngToken), MIN_DEPOSIT, MIN_WITHDRAW);
        assertEq(newBridge.ngtToken(), address(ngToken));
        assertEq(newBridge.minDepositAmount(), MIN_DEPOSIT);
        assertEq(newBridge.minWithdrawAmount(), MIN_WITHDRAW);
        assertEq(newBridge.withdrawalFeeBps(), 20);
        assertEq(newBridge.feeRecipient(), admin);
    }

    /*//////////////////////////////////////////////////////////////
                        DEPOSIT REQUEST TESTS
    //////////////////////////////////////////////////////////////*/
    function testRequestDepositHappyPath() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        BankBridge.DepositRequest memory deposit = bankBridge.getDeposit(depositRef);
        assertEq(deposit.user, user);
        assertEq(deposit.ngnAmount, ngnAmount);
        assertEq(uint8(deposit.status), uint8(BankBridge.DepositStatus.Pending));
        assertEq(deposit.requestedAt, block.timestamp);
        assertEq(deposit.ngtMinted, 0);
    }

    function testRequestDepositBelowMinimum() public {
        uint256 smallAmount = 50 * 10**18;

        vm.prank(user);
        vm.expectRevert("BankBridge: amount too small");
        bankBridge.requestDeposit(smallAmount);
    }

    function testRequestDepositWhenPaused() public {
        vm.prank(admin);
        bankBridge.pause();

        vm.prank(user);
        vm.expectRevert();
        bankBridge.requestDeposit(500 * 10**18);
    }

    function testUserDepositHistory() public {
        uint256 amount1 = 500 * 10**18;
        uint256 amount2 = 1000 * 10**18;

        vm.startPrank(user);
        bytes32 ref1 = bankBridge.requestDeposit(amount1);
        bytes32 ref2 = bankBridge.requestDeposit(amount2);
        vm.stopPrank();

        bytes32[] memory userDeposits = bankBridge.getUserDeposits(user);
        assertEq(userDeposits.length, 2);
        assertEq(userDeposits[0], ref1);
        assertEq(userDeposits[1], ref2);
    }

    /*//////////////////////////////////////////////////////////////
                        DEPOSIT CONFIRMATION TESTS
    //////////////////////////////////////////////////////////////*/
    function testConfirmDepositHappyPath() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_123"));

        vm.prank(oracle);
        bankBridge.confirmDeposit(depositRef, txHash, ngnAmount);

        BankBridge.DepositRequest memory deposit = bankBridge.getDeposit(depositRef);
        assertEq(uint8(deposit.status), uint8(BankBridge.DepositStatus.Confirmed));
        assertEq(deposit.txHash, txHash);
        assertEq(deposit.ngtMinted, ngnAmount);
        assertEq(ngToken.balanceOf(user), ngnAmount);
    }

    function testConfirmDepositWithOverpayment() public {
        uint256 ngnAmount = 500 * 10**18;
        uint256 actualAmount = 600 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_456"));

        vm.prank(oracle);
        bankBridge.confirmDeposit(depositRef, txHash, actualAmount);

        assertEq(ngToken.balanceOf(user), actualAmount);
    }

    function testConfirmDepositWithUnderpayment() public {
        uint256 ngnAmount = 500 * 10**18;
        uint256 actualAmount = 400 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_789"));

        vm.prank(oracle);
        vm.expectRevert("BankBridge: actual amount less than requested");
        bankBridge.confirmDeposit(depositRef, txHash, actualAmount);
    }

    function testConfirmDepositOnlyOracle() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_101"));

        vm.prank(user);
        vm.expectRevert();
        bankBridge.confirmDeposit(depositRef, txHash, ngnAmount);
    }

    function testConfirmDepositTxHashReuse() public {
        uint256 ngnAmount = 500 * 10**18;
        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_reuse"));

        vm.prank(user);
        bytes32 depositRef1 = bankBridge.requestDeposit(ngnAmount);

        vm.prank(oracle);
        bankBridge.confirmDeposit(depositRef1, txHash, ngnAmount);

        vm.prank(user);
        bytes32 depositRef2 = bankBridge.requestDeposit(ngnAmount);

        vm.prank(oracle);
        vm.expectRevert("BankBridge: bank transaction already used");
        bankBridge.confirmDeposit(depositRef2, txHash, ngnAmount);
    }

    function testConfirmDepositInvalidReference() public {
        bytes32 invalidRef = keccak256(abi.encodePacked("invalid"));
        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_invalid"));

        vm.prank(oracle);
        vm.expectRevert("BankBridge: invalid deposit reference");
        bankBridge.confirmDeposit(invalidRef, txHash, 500 * 10**18);
    }

    /*//////////////////////////////////////////////////////////////
                        DEPOSIT CANCELLATION TESTS
    //////////////////////////////////////////////////////////////*/
    function testCancelDepositHappyPath() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        vm.prank(operator);
        bankBridge.cancelDeposit(depositRef, "User requested cancellation");

        BankBridge.DepositRequest memory deposit = bankBridge.getDeposit(depositRef);
        assertEq(uint8(deposit.status), uint8(BankBridge.DepositStatus.Cancelled));
    }

    function testCancelDepositOnlyOperator() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        vm.prank(user);
        vm.expectRevert();
        bankBridge.cancelDeposit(depositRef, "Not operator");
    }

    function testCancelConfirmedDeposit() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);

        bytes32 txHash = keccak256(abi.encodePacked("bank_tx_confirm"));
        vm.prank(oracle);
        bankBridge.confirmDeposit(depositRef, txHash, ngnAmount);

        vm.prank(operator);
        vm.expectRevert("BankBridge: can only cancel pending deposits");
        bankBridge.cancelDeposit(depositRef, "Cannot cancel confirmed");
    }

    /*//////////////////////////////////////////////////////////////
                        WITHDRAWAL REQUEST TESTS
    //////////////////////////////////////////////////////////////*/
    function testRequestWithdrawalHappyPath() public {
        uint256 ngtAmount = 1000 * 10**18;
        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        BankBridge.WithdrawalRequest memory withdrawal = bankBridge.getWithdrawal(withdrawId);
        assertEq(withdrawal.user, user);
        assertEq(withdrawal.ngtAmount, ngtAmount);

        uint256 fee = (ngtAmount * 20) / 10000;
        uint256 expectedNgnAmount = ngtAmount - fee;
        assertEq(withdrawal.ngnAmount, expectedNgnAmount);

        assertEq(withdrawal.bankAccount, USER_BANK_ACCOUNT);
        assertEq(withdrawal.bankCode, USER_BANK_CODE);
        assertEq(uint8(withdrawal.status), uint8(BankBridge.WithdrawStatus.Pending));

        assertEq(ngToken.balanceOf(user), 0);
        assertEq(ngToken.balanceOf(admin), fee);
    }

    function testRequestWithdrawalBelowMinimum() public {
        uint256 smallAmount = 50 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, smallAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), smallAmount);
        vm.expectRevert("BankBridge: amount too small");
        bankBridge.requestWithdrawal(smallAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();
    }

    function testRequestWithdrawalMissingBankAccount() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        vm.expectRevert("BankBridge: bank account required");
        bankBridge.requestWithdrawal(ngtAmount, "", USER_BANK_CODE);
        vm.stopPrank();
    }

    function testRequestWithdrawalMissingBankCode() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        vm.expectRevert("BankBridge: bank code required");
        bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, "");
        vm.stopPrank();
    }

    function testRequestWithdrawalWhenPaused() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.prank(admin);
        bankBridge.pause();

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        vm.expectRevert();
        bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();
    }

    function testUserWithdrawalHistory() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, 2 * ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), 2 * ngtAmount);
        uint256 id1 = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        uint256 id2 = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        uint256[] memory userWithdrawals = bankBridge.getUserWithdrawals(user);
        assertEq(userWithdrawals.length, 2);
        assertEq(userWithdrawals[0], id1);
        assertEq(userWithdrawals[1], id2);
    }

    /*//////////////////////////////////////////////////////////////
                        WITHDRAWAL PROCESSING TESTS
    //////////////////////////////////////////////////////////////*/
    function testProcessWithdrawalHappyPath() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_123"));

        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        BankBridge.WithdrawalRequest memory withdrawal = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(withdrawal.status), uint8(BankBridge.WithdrawStatus.Processing));
        assertEq(withdrawal.txHash, txHash);
    }

    function testProcessWithdrawalOnlyOracle() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_456"));

        vm.prank(user);
        vm.expectRevert();
        bankBridge.processWithdrawal(withdrawId, txHash);
    }

    function testProcessWithdrawalTxHashReuse() public {
        uint256 ngtAmount = 1000 * 10**18;
        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_reuse"));

        vm.prank(admin);
        ngToken.mint(user, 2 * ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), 2 * ngtAmount);
        uint256 withdrawId1 = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        uint256 withdrawId2 = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId1, txHash);

        vm.prank(oracle);
        vm.expectRevert("BankBridge: bank transaction already used");
        bankBridge.processWithdrawal(withdrawId2, txHash);
    }

    /*//////////////////////////////////////////////////////////////
                    WITHDRAWAL COMPLETION TESTS
    //////////////////////////////////////////////////////////////*/
    function testCompleteWithdrawalHappyPath() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_789"));

        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        vm.prank(oracle);
        bankBridge.completeWithdrawal(withdrawId);

        BankBridge.WithdrawalRequest memory withdrawal = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(withdrawal.status), uint8(BankBridge.WithdrawStatus.Completed));
    }

    function testCompleteWithdrawalOnlyOracle() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        vm.prank(user);
        vm.expectRevert();
        bankBridge.completeWithdrawal(withdrawId);
    }

    /*//////////////////////////////////////////////////////////////
                        WITHDRAWAL FAILURE TESTS
    //////////////////////////////////////////////////////////////*/
    function testWithdrawalFailureHappyPath() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_fail"));

        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        vm.prank(oracle);
        bankBridge.failWithdrawal(withdrawId, "Bank transfer rejected");

        BankBridge.WithdrawalRequest memory withdrawal = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(withdrawal.status), uint8(BankBridge.WithdrawStatus.Failed));
        assertEq(withdrawal.failReason, "Bank transfer rejected");

        // User gets full NGT refunded when withdrawal fails
        assertEq(ngToken.balanceOf(user), ngtAmount);
    }

    function testWithdrawalFailureOnlyOracle() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("bank_payment_fail2"));

        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        vm.prank(user);
        vm.expectRevert();
        bankBridge.failWithdrawal(withdrawId, "Bank transfer rejected");
    }

    /*//////////////////////////////////////////////////////////////
                        ADMIN FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/
    function testSetMinimumAmounts() public {
        uint256 newMinDeposit = 500 * 10**18;
        uint256 newMinWithdraw = 500 * 10**18;

        vm.prank(admin);
        bankBridge.setMinimumAmounts(newMinDeposit, newMinWithdraw);

        assertEq(bankBridge.minDepositAmount(), newMinDeposit);
        assertEq(bankBridge.minWithdrawAmount(), newMinWithdraw);
    }

    function testSetMinimumAmountsOnlyAdmin() public {
        uint256 newMinDeposit = 500 * 10**18;
        uint256 newMinWithdraw = 500 * 10**18;

        vm.prank(user);
        vm.expectRevert();
        bankBridge.setMinimumAmounts(newMinDeposit, newMinWithdraw);
    }

    function testSetWithdrawalFee() public {
        uint256 newFee = 100;

        vm.prank(admin);
        bankBridge.setWithdrawalFee(newFee);

        assertEq(bankBridge.withdrawalFeeBps(), newFee);
    }

    function testSetWithdrawalFeeTooHigh() public {
        uint256 tooHighFee = 1001;

        vm.prank(admin);
        vm.expectRevert("BankBridge: fee cannot exceed 10%");
        bankBridge.setWithdrawalFee(tooHighFee);
    }

    function testSetFeeRecipient() public {
        address newFeeRecipient = makeAddr("newFeeRecipient");

        vm.prank(admin);
        bankBridge.setFeeRecipient(newFeeRecipient);

        assertEq(bankBridge.feeRecipient(), newFeeRecipient);
    }

    function testSetFeeRecipientZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert("BankBridge: fee recipient cannot be zero address");
        bankBridge.setFeeRecipient(address(0));
    }

    function testPauseUnpause() public {
        vm.prank(admin);
        bankBridge.pause();
        assertTrue(bankBridge.paused());

        vm.prank(admin);
        bankBridge.unpause();
        assertFalse(bankBridge.paused());
    }

    /*//////////////////////////////////////////////////////////////
                        INTEGRATION TESTS
    //////////////////////////////////////////////////////////////*/
    function testFullDepositWorkflow() public {
        uint256 ngnAmount = 500 * 10**18;

        vm.prank(user);
        bytes32 depositRef = bankBridge.requestDeposit(ngnAmount);
        BankBridge.DepositRequest memory d1 = bankBridge.getDeposit(depositRef);
        assertEq(uint8(d1.status), uint8(BankBridge.DepositStatus.Pending));

        bytes32 txHash = keccak256(abi.encodePacked("complete_tx"));
        vm.prank(oracle);
        bankBridge.confirmDeposit(depositRef, txHash, ngnAmount);
        BankBridge.DepositRequest memory d2 = bankBridge.getDeposit(depositRef);
        assertEq(uint8(d2.status), uint8(BankBridge.DepositStatus.Confirmed));
        assertEq(ngToken.balanceOf(user), ngnAmount);
    }

    function testFullWithdrawalWorkflow() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        BankBridge.WithdrawalRequest memory w1 = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(w1.status), uint8(BankBridge.WithdrawStatus.Pending));

        bytes32 txHash = keccak256(abi.encodePacked("withdrawal_tx"));
        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        BankBridge.WithdrawalRequest memory w2 = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(w2.status), uint8(BankBridge.WithdrawStatus.Processing));

        vm.prank(oracle);
        bankBridge.completeWithdrawal(withdrawId);

        BankBridge.WithdrawalRequest memory w3 = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(w3.status), uint8(BankBridge.WithdrawStatus.Completed));
    }

    function testFullWithdrawalFailureWorkflow() public {
        uint256 ngtAmount = 1000 * 10**18;

        vm.prank(admin);
        ngToken.mint(user, ngtAmount);

        vm.startPrank(user);
        ngToken.approve(address(bankBridge), ngtAmount);
        uint256 withdrawId = bankBridge.requestWithdrawal(ngtAmount, USER_BANK_ACCOUNT, USER_BANK_CODE);
        vm.stopPrank();

        bytes32 txHash = keccak256(abi.encodePacked("failed_withdrawal_tx"));
        vm.prank(oracle);
        bankBridge.processWithdrawal(withdrawId, txHash);

        vm.prank(oracle);
        bankBridge.failWithdrawal(withdrawId, "Insufficient funds in bank account");

        BankBridge.WithdrawalRequest memory w = bankBridge.getWithdrawal(withdrawId);
        assertEq(uint8(w.status), uint8(BankBridge.WithdrawStatus.Failed));

        // User gets full NGT refunded when withdrawal fails
        assertEq(ngToken.balanceOf(user), ngtAmount);
    }
}