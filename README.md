# NgToken (NGT) - Nigerian Naira Stablecoin

A fully collateralized Nigerian Naira stablecoin built on Ethereum, enabling seamless conversion between NGN and cryptocurrency with transparent reserves and direct bank account integration.

## Overview

NgToken (NGT) is a 1:1 NGN-backed stablecoin that bridges traditional Nigerian banking with decentralized finance. Each NGT token is backed by 1 Nigerian Naira held in audited reserve accounts, providing transparency, stability, and easy access to crypto markets for Nigerians.

### Key Features

- **1:1 NGN Backing**: Every token is backed by 1 Nigerian Naira in audited reserves
- **Bank Integration**: Direct deposit and withdrawal to Nigerian bank accounts
- **Transparent Reserves**: On-chain proof of collateralization
- **Easy Swaps**: Seamless conversion to other cryptocurrencies and foreign currencies
- **Regulatory Compliant**: Built with Nigerian financial regulations in mind
- **Low Fees**: Minimal transaction costs for deposits and withdrawals

## Why NgToken?

Nigeria has one of the highest crypto adoption rates globally, but Nigerians face challenges:
- Limited access to stable crypto-fiat bridges
- High remittance costs
- Naira volatility concerns
- Banking restrictions on crypto

NgToken solves these by providing a regulated, transparent, and accessible stablecoin tied to the Nigerian Naira.

## Technical Architecture

### Tech Stack

- **Smart Contracts**: Solidity + Foundry
- **Blockchain**: Ethereum (with plans for L2 deployment)
- **Testing Framework**: Foundry (forge test)
- **Reserve Proof**: Chainlink Proof of Reserve
- **Bank Integration**: Paystack/Flutterwave API
- **Frontend**: React + ethers.js

### Contract Structure

```
NgToken/
├── src/
│   ├── NgToken.sol           # Main ERC20 stablecoin contract
│   ├── ReserveManager.sol    # Manages NGN reserves and minting
│   ├── BankBridge.sol        # Handles bank deposits/withdrawals
│   └── Treasury.sol          # Holds collateral and manages attestations
├── script/
│   ├── Deploy.s.sol          # Deployment scripts
│   └── Interact.s.sol        # Testing interaction scripts
├── test/
│   ├── NgToken.t.sol         # Token tests
│   ├── ReserveManager.t.sol  # Reserve management tests
│   └── Integration.t.sol     # End-to-end tests
└── foundry.toml              # Foundry configuration
```

## Installation & Setup

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation)
- Node.js 16+ (for frontend)
- MetaMask or similar web3 wallet

### Clone & Install

```bash
# Clone the repository
git clone https://github.com/yourorg/ngtoken
cd ngtoken

# Install dependencies
forge install

# Compile contracts
forge build

# Run tests
forge test

# Run tests with verbose output
forge test -vvv
```

### Environment Setup

Create a `.env` file:

```env
# Network RPC
SEPOLIA_RPC_URL=your_alchemy_or_infura_url
MAINNET_RPC_URL=your_mainnet_rpc

# Private keys (NEVER commit these)
PRIVATE_KEY=your_deployer_private_key
ADMIN_KEY=your_admin_private_key

# Etherscan
ETHERSCAN_API_KEY=your_etherscan_key

# Bank API (Testnet)
PAYSTACK_SECRET_KEY=your_paystack_test_key
FLUTTERWAVE_SECRET_KEY=your_flutterwave_test_key
```

## 5 Testable Milestones

### Milestone 1: Basic Token Deployment & Minting ✅

**Goal**: Deploy a basic ERC20 token and test minting/burning

**What You'll See**:
- Token deployed on testnet
- Admin can mint tokens
- Users can transfer tokens
- Burn functionality works

**Testing**:
```bash
# Deploy to local testnet
forge test --match-contract NgTokenTest -vv

# Deploy to Sepolia testnet
forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast

# Verify deployment
forge verify-contract <ADDRESS> src/NgToken.sol:NgToken --chain sepolia
```

**Success Criteria**:
- ✅ Token appears in MetaMask
- ✅ Can send tokens between addresses
- ✅ Total supply tracked correctly
- ✅ Only admin can mint

---

### Milestone 2: Reserve Management & Collateralization ✅

**Goal**: Implement reserve tracking with transparent collateralization

**What You'll See**:
- Reserve ratio displayed (should always be ≥100%)
- Mock bank deposits increase reserves
- Minting requires sufficient reserves
- Reserve attestation system

**Testing**:
```bash
# Test reserve management
forge test --match-contract ReserveManagerTest -vv

# Interact with deployed contract
forge script script/Interact.s.sol --sig "testReserveRatio()" --rpc-url $SEPOLIA_RPC_URL
```

**Success Criteria**:
- ✅ Cannot mint without backing
- ✅ Reserve ratio = (Total Reserves / Total Supply) × 100%
- ✅ Reserve updates tracked on-chain
- ✅ View reserve data in block explorer

---

### Milestone 3: Mock Bank Integration ✅

**Goal**: Simulate bank deposit/withdrawal flow

TRADITIONAL BANKING          BLOCKCHAIN
     (NGN)                     (NGT)

┌─────────────┐           ┌──────────────┐
│ User's Bank │           │ User's Wallet│
│  Account    │           │  (MetaMask)  │
└──────┬──────┘           └──────▲───────┘
       │                         │
       │ 1. Send NGN             │ 4. Receive NGT
       │ w/ reference            │
       ▼                         │
┌─────────────┐           ┌──────┴───────┐
│ NgToken     │◄─────────►│ BankBridge   │
│ Bank Account│  3. Verify│   Contract   │
│ (FirstBank) │   balance │              │
└─────────────┘           └──────▲───────┘
       ▲                         │
       │                         │
       │ 2. Check deposits       │
       │                         │
┌──────┴──────┐           ┌──────┴───────┐
│  Paystack   │           │   Oracle     │
│     API     │           │   Service    │
└─────────────┘           └──────────────┘

**What You'll See**:
- Mock deposit: User "deposits" NGN → receives NGT
- Mock withdrawal: User burns NGT → simulated bank transfer
- Transaction history and status tracking
- KYC status verification

**Testing**:
```bash
# Test bank bridge
forge test --match-contract BankBridgeTest -vv

# Simulate deposit flow
cast send <BANK_BRIDGE_ADDRESS> "mockDeposit(address,uint256)" <USER_ADDRESS> 10000 --rpc-url $SEPOLIA_RPC_URL

# Check balance
cast call <NGT_TOKEN_ADDRESS> "balanceOf(address)" <USER_ADDRESS> --rpc-url $SEPOLIA_RPC_URL
```

**Success Criteria**:
- ✅ Mock deposit increases user NGT balance
- ✅ Withdrawal burns tokens and creates withdrawal request
- ✅ Events emitted for tracking
- ✅ Status can be queried on-chain

---

### Milestone 4: DEX Integration & Swaps ✅

**Goal**: Enable swapping NGT for other tokens

**What You'll See**:
- NGT/USDC liquidity pool on Uniswap
- Swap NGT for USDC, ETH, or other tokens
- Price oracle integration
- Slippage protection

**Testing**:
```bash
# Deploy liquidity pool
forge script script/Deploy.s.sol --sig "deployLiquidityPool()" --rpc-url $SEPOLIA_RPC_URL --broadcast

# Add liquidity
forge script script/Interact.s.sol --sig "addLiquidity(uint256,uint256)" 100000 100 --rpc-url $SEPOLIA_RPC_URL

# Test swap on Uniswap testnet
# Use Uniswap UI or:
cast send <UNISWAP_ROUTER> "swapExactTokensForTokens(...)" --rpc-url $SEPOLIA_RPC_URL
```

**Success Criteria**:
- ✅ Can swap NGT to USDC on Uniswap
- ✅ Can swap back USDC to NGT
- ✅ Prices reflect actual exchange rates
- ✅ Liquidity visible on Uniswap analytics

---

### Milestone 5: Full Integration & Dashboard ✅

**Goal**: Complete end-to-end system with user dashboard

**What You'll See**:
- Web dashboard showing:
  - Your NGT balance
  - Reserve ratio (real-time)
  - Deposit NGN button (mock)
  - Withdraw to bank button
  - Swap to other currencies
  - Transaction history

**Testing**:
```bash
# Install frontend dependencies
cd frontend
npm install

# Configure environment
cp .env.example .env
# Edit .env with your contract addresses

# Run development server
npm run dev

# Open http://localhost:5173
```

**User Flow Test**:
1. **Connect Wallet**: Click "Connect Wallet" in dashboard
2. **Mock Deposit**: Enter amount → Click "Deposit NGN" → Approve → Confirm
3. **Check Balance**: See NGT appear in wallet
4. **View Reserves**: Check reserve ratio (should show >100%)
5. **Swap**: Use swap interface to trade NGT → USDC
6. **Withdraw**: Click "Withdraw" → Enter amount → Confirm → See pending status

**Success Criteria**:
- ✅ Dashboard loads and connects to wallet
- ✅ Real-time balance updates
- ✅ All actions (deposit/withdraw/swap) work
- ✅ Transaction history shows correctly
- ✅ Reserve transparency visible

---

## Smart Contract Details

### NgToken.sol (ERC20)

Core stablecoin contract with mint/burn capabilities.

```solidity
// Key functions
function mint(address to, uint256 amount) external onlyMinter
function burn(uint256 amount) external
function balanceOf(address account) external view returns (uint256)
```

### ReserveManager.sol

Manages collateralization and reserve attestations.

```solidity
// Key functions
function getReserveRatio() external view returns (uint256)
function updateReserves(uint256 newReserveAmount) external onlyOracle
function canMint(uint256 amount) external view returns (bool)
```

### BankBridge.sol

Handles off-chain bank integration (mock for testnet).

```solidity
// Key functions
function requestDeposit(uint256 ngnAmount, bytes32 reference) external
function fulfillDeposit(bytes32 reference, address user) external onlyOperator
function requestWithdrawal(uint256 ngtAmount, string bankAccount) external
```

## Security Considerations

1. **Multi-sig Control**: Admin functions require 2/3 signatures
2. **Rate Limiting**: Deposits/withdrawals limited to prevent abuse
3. **KYC/AML**: User verification required for large amounts
4. **Reserve Audits**: Monthly third-party audits
5. **Emergency Pause**: Circuit breaker for security incidents

## Compliance & Regulations

- **CBN Guidelines**: Compliant with Central Bank of Nigeria digital asset framework
- **SEC Nigeria**: Securities compliance for token offerings
- **AML/CTF**: Anti-money laundering checks via bank partners
- **Data Protection**: NDPR compliant user data handling

## Roadmap

**Phase 1** (Current): Testnet deployment and testing
**Phase 2**: Security audits and regulatory approval
**Phase 3**: Mainnet launch with limited access
**Phase 4**: Full public launch
**Phase 5**: Layer 2 deployment for lower fees
**Phase 6**: Mobile app and expanded bank partnerships

## Testing Checklist

Before mainnet deployment, ensure:

- [ ] All unit tests pass (`forge test`)
- [ ] Integration tests complete successfully
- [ ] Gas optimization reviewed
- [ ] Security audit completed
- [ ] Reserve attestation working
- [ ] Bank integration tested (sandbox)
- [ ] Frontend thoroughly tested
- [ ] Emergency procedures documented
- [ ] Regulatory approval obtained

## Contributing

We welcome contributions! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit changes (`git commit -m 'Add amazing feature'`)
4. Push to branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## Resources

- **Documentation**: [docs.ngtoken.io](https://docs.ngtoken.io)
- **Testnet Faucet**: [faucet.ngtoken.io](https://faucet.ngtoken.io)
- **Block Explorer**: [sepolia.etherscan.io](https://sepolia.etherscan.io)
- **Discord**: [discord.gg/ngtoken](https://discord.gg/ngtoken)
- **Foundry Book**: [book.getfoundry.sh](https://book.getfoundry.sh)

## License

MIT License - see [LICENSE](LICENSE) for details

## Contact

- **Email**: dev@ngtoken.io
- **Twitter**: [@NgTokenOfficial](https://twitter.com/ngtokenofficial)
- **Website**: [ngtoken.io](https://ngtoken.io)

## Disclaimer

NgToken is experimental software. Use at your own risk. Always verify reserve attestations and understand the risks of stablecoins. Not financial advice.

---

# NgToken Bridge: Multi-Stablecoin Integration
 
**Swap USDC, USDT, DAI, and other stablecoins for NgToken (and vice versa)**
 
## 🎯 What This Adds
 
Convert between NgToken and popular stablecoins:
- **USDC** ↔ **NGT**
- **USDT** ↔ **NGT**  
- **DAI** ↔ **NGT**
- Any ERC20 ↔ NGT

**Built with ❤️ for Nigeria's crypto community**