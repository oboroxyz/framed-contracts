# FRAMED Contracts

Smart contracts for the FRAMED platform. Built with [Foundry](https://book.getfoundry.sh/).

## Overview

FRAMED is a platform with subscription-based content access. These contracts handle:

- **Subscription NFTs** - EIP-5643 compliant NFTs representing content subscriptions
- **Payment Splitting** - Dynamic revenue distribution between artists, platform, and referrers

## Contracts

### FramedSubscriptionNFT

EIP-5643 compliant subscription NFT for content access on Base L2.

| Function                                 | Description                      |
| ---------------------------------------- | -------------------------------- |
| `mint(contentId, duration, referrer)`    | Mint subscription (1-12 months)  |
| `renewSubscription(tokenId, duration)`   | Extend existing subscription     |
| `cancelSubscription(tokenId)`            | Cancel auto-renewal              |
| `isActive(tokenId)`                      | Check if subscription is active  |
| `hasActiveSubscription(user, contentId)` | Check user's subscription status |

### FramedPaymentSplitter

Handles USDC payment distribution with configurable splits.

**Default Split:**
- Artist: 85% (90% without referrer)
- Platform: 10%
- Referrer: 5%

| Function                                         | Description                      |
| ------------------------------------------------ | -------------------------------- |
| `distribute(contentId, amount, referrer)`        | Distribute payment to recipients |
| `setContentSplit(contentId, recipients, shares)` | Configure content-specific split |
| `setArtistDefault(recipients, shares)`           | Set artist's default split       |
| `lockContentSplit(contentId)`                    | Permanently lock a split config  |

## Contract Addresses

| Contract              | Base Sepolia                                 | Base Mainnet                                 |
| --------------------- | -------------------------------------------- | -------------------------------------------- |
| FramedSubscriptionNFT | TBD                                          | TBD                                          |
| FramedPaymentSplitter | TBD                                          | TBD                                          |
| USDC                  | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` |

## Development

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation)

### Build

```bash
forge build
```

### Test

```bash
forge test
```

Run with verbosity:

```bash
forge test -vvv
```

### Format

```bash
forge fmt
```

### Gas Snapshots

```bash
forge snapshot
```

## Deployment

### Environment Setup

```bash
export PRIVATE_KEY=<deployer_private_key>
export PLATFORM_ADDRESS=<platform_fee_recipient>
export USDC_ADDRESS=0x036CbD53842c5426634e7929541eC2318f3dCF7e  # Base Sepolia
```

### Deploy to Testnet

```bash
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url https://sepolia.base.org \
  --broadcast \
  --verify
```

### Deploy to Mainnet

```bash
export USDC_ADDRESS=0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url https://mainnet.base.org \
  --broadcast \
  --verify
```

## Architecture

```
src/
├── FramedSubscriptionNFT.sol   # EIP-5643 subscription NFT
├── FramedPaymentSplitter.sol   # Revenue distribution
└── interfaces/
    └── IERC5643.sol            # EIP-5643 interface

test/
├── FramedSubscriptionNFT.t.sol
├── FramedPaymentSplitter.t.sol
└── mocks/
    └── MockERC20.sol

script/
└── Deploy.s.sol
```

## Standards

- [EIP-5643](https://eips.ethereum.org/EIPS/eip-5643) - Subscription NFTs
- [ERC-721](https://eips.ethereum.org/EIPS/eip-721) - Non-Fungible Token Standard
- [ERC-20](https://eips.ethereum.org/EIPS/eip-20) - Token Standard (USDC payments)

## Security

- ReentrancyGuard on all payment functions
- Ownable access control for admin functions
- SafeERC20 for token transfers
- Split configuration locking for immutable revenue sharing

## License

MIT
