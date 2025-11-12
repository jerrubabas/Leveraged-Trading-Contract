# 🚀 Leveraged Trading Contract

A comprehensive Clarity smart contract for leveraged trading with advanced margin management capabilities. Perfect for learning DeFi concepts and margin trading mechanics on the Stacks blockchain.

## 🎯 Features

- 📈 **Leveraged Trading** - Open long/short positions with up to 10x leverage
- 💰 **Margin Management** - Sophisticated margin requirements and maintenance
- ⚡ **Liquidation System** - Automatic position liquidation when margin falls below threshold
- 🛡️ **Stop-Loss & Take-Profit Orders** - Automated risk management with price-triggered position closure
- 📊 **Position History & Analytics** - Comprehensive trading performance tracking and analytics
- 🎁 **Referral & Rewards System** - Tiered rewards with fee sharing for viral growth
- 🔒 **Risk Management** - Built-in safeguards and position monitoring
- 💎 **Multi-Asset Support** - Trade BTC, ETH, SOL and other assets
- 🎛️ **Platform Controls** - Admin functions for price feeds and market status

## 📋 Contract Overview

### Key Parameters
- **Max Leverage**: 10x
- **Liquidation Threshold**: 80% margin ratio
- **Maintenance Margin**: 10% of position size
- **Platform Fee**: 0.5% (configurable)

### Core Functions

#### 💵 Balance Management
```clarity
(deposit (amount uint))          ;; Deposit STX to trading account
(withdraw (amount uint))         ;; Withdraw STX from account
```

#### 📊 Position Management
```clarity
(open-position (asset (string-ascii 10)) (size uint) (leverage uint) (is-long bool))
(close-position (position-id uint))
(add-margin (position-id uint) (amount uint))
(liquidate-position (user principal) (position-id uint))
```

#### 🛡️ Risk Management Orders
```clarity
(set-stop-loss (position-id uint) (price-target uint))
(set-take-profit (position-id uint) (price-target uint))
(cancel-stop-loss (position-id uint))
(cancel-take-profit (position-id uint))
(execute-stop-loss-order (user principal) (position-id uint))
(execute-take-profit-order (user principal) (position-id uint))
```

#### 🔍 View Functions
```clarity
(get-user-balance (user principal))
(get-position (user principal) (position-id uint))
(get-position-pnl (user principal) (position-id uint))
(get-margin-ratio (user principal) (position-id uint))
(is-liquidatable (user principal) (position-id uint))
(get-stop-loss-order (user principal) (position-id uint))
(get-take-profit-order (user principal) (position-id uint))
(has-active-orders (user principal) (position-id uint))
(check-order-triggers (user principal) (position-id uint))
```

#### 📊 Performance Analytics
```clarity
(get-user-trading-stats (user principal))
(get-trade-history (user principal) (trade-id uint))
(calculate-win-rate (user principal))
(get-profit-loss-ratio (user principal))
(get-performance-summary (user principal))
(get-recent-trades (user principal) (count uint))
```

#### 🎁 Referral System
```clarity
(register-referral (referrer principal))
(claim-referral-rewards)
(get-referral-relationship (user principal))
(get-referrer-stats (referrer principal))
(get-unclaimed-rewards (user principal))
(calculate-referral-earnings (user principal))
(get-referral-tier-info (user principal))
```

## 🛠️ Setup & Usage

### Prerequisites
- Clarinet CLI installed
- Stacks wallet for testing

### Installation
```bash
git clone <repository-url>
cd leveraged-trading-contract
clarinet check
```

### Testing
```bash
clarinet test
```

### Deployment
```bash
clarinet deploy
```

## 💡 Usage Examples

### 1. Deposit Funds
```clarity
(contract-call? .leveraged-trading-contract deposit u1000000)
```

### 2. Open Long Position
```clarity
(contract-call? .leveraged-trading-contract open-position "BTC" u500000 u5 true)
```

### 3. Check Position Status
```clarity
(contract-call? .leveraged-trading-contract get-position tx-sender u1)
```

### 4. Set Stop-Loss Order
```clarity
(contract-call? .leveraged-trading-contract set-stop-loss u1 u45000)
```

### 5. Set Take-Profit Order
```clarity
(contract-call? .leveraged-trading-contract set-take-profit u1 u55000)
```

### 6. View Trading Performance
```clarity
(contract-call? .leveraged-trading-contract get-performance-summary tx-sender)
```

### 7. Register with Referral Code
```clarity
(contract-call? .leveraged-trading-contract register-referral 'SP2ABC...XYZ)
```

### 8. Claim Referral Rewards
```clarity
(contract-call? .leveraged-trading-contract claim-referral-rewards)
```

### 9. Close Position
```clarity
(contract-call? .leveraged-trading-contract close-position u1)
```

## 🔧 Admin Functions

### Set Asset Price
```clarity
(contract-call? .leveraged-trading-contract set-asset-price "BTC" u55000)
```

### Toggle Market Status
```clarity
(contract-call? .leveraged-trading-contract set-market-status "BTC" true)
```

## ⚠️ Risk Management

### Liquidation Mechanics
- Positions are liquidated when margin ratio falls below 80%
- Liquidators receive 5% of the margin as reward
- Remaining margin is returned to position holder

### Margin Requirements
- Initial margin = Position size / Leverage
- Maintenance margin = 10% of position size
- Additional margin can be added to prevent liquidation

## 📊 Supported Assets

| Asset | Symbol | Initial Price |
|-------|--------|---------------|
| Bitcoin | BTC | 50,000 |
| Ethereum | ETH | 3,000 |
| Solana | SOL | 100 |

## 🏗️ Architecture

The contract uses several key data structures:
- **user-balances**: Track STX balances for each user
- **positions**: Store position details with unique IDs
- **asset-prices**: Maintain current asset prices
- **market-status**: Control market open/close status
- **referral-relationships**: Track referrer-referee connections
- **referrer-stats**: Store referral performance metrics
- **unclaimed-rewards**: Track pending referral rewards

## 🎁 Referral System Details

### Reward Structure
- **Referral Reward Rate**: 20% of platform fees from referred traders
- **Referee Discount**: 5% fee discount for referred users
- **Tier 1** (0-4 referrals): Base 20% reward rate
- **Tier 2** (5-19 referrals): 25% reward rate (+5% bonus)
- **Tier 3** (20+ referrals): 30% reward rate (+10% bonus)

### How It Works
1. New users register with a referrer's address
2. Referred users get 5% discount on trading fees
3. Referrers earn rewards from their referrals' trading activity
4. Tier upgrades happen automatically based on total referrals
5. Rewards accumulate and can be claimed anytime

## 🤝 Contributing

1. Fork the repository
2. Create your feature branch
3. Commit your changes
4. Push to the branch
5. Create a Pull Request

## 📄 License

This project is licensed under the MIT License.

## 🚨 Disclaimer

This is educational software for learning purposes. Use at your own risk. Not audited for production use.
