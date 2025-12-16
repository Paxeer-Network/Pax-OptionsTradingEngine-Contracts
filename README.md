<p align="center">
  <img src="https://www.paxeer.app/logo.DexyTq8F.png" alt="Paxeer Network" width="200">
</p>



[![Build Status](https://img.shields.io/badge/build-passing-brightgreen)](https://github.com/paxeer/paxeer)
[![License](https://img.shields.io/badge/license-LGPL%20v3-blue)](LICENSE)
[![Chain ID](https://img.shields.io/badge/mainnet-229-purple)](https://paxeer.network)
[![Chain ID](https://img.shields.io/badge/testnet-80000-orange)](https://testnet.paxeer.network)




# Paxeer Options Trading System

A comprehensive on-chain options trading system for tokenized stocks and cryptocurrencies deployed on the Paxeer Network.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           OPTIONS TRADING SYSTEM                            │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐                   │
│  │   Frontend   │◄──►│  Controller  │◄──►│   Backend    │                   │
│  │    (DApp)    │    │   Contract   │    │   Services   │                   │
│  └──────────────┘    └──────┬───────┘    └───────┬──────┘                   │
│                             │                    │                          │
│         ┌───────────────────┼────────────────────┼───────────────┐          │
│         │                   ▼                    ▼               │          │
│         │    ┌──────────────────────────────────────────────┐    │          │
│         │    │              CORE CONTRACTS                  │    │          │
│         │    │                                              │    │          │
│         │    │  ┌────────────┐  ┌────────────┐  ┌────────┐  │    │          │
│         │    │  │  Options   │  │   Order    │  │ Liquid │  │    │          │
│         │    │  │   Engine   │  │    Book    │  │  Pool  │  │    │          │
│         │    │  └─────┬──────┘  └─────┬──────┘  └───┬────┘  │    │          │
│         │    │        │               │             │       │    │          │
│         │    │        └───────────────┼─────────────┘       │    │          │
│         │    │                        ▼                     │    │          │
│         │    │  ┌────────────┐  ┌────────────┐  ┌────────┐  │    │          │
│         │    │  │ Collateral │  │ Settlement │  │  Risk  │  │    │          │
│         │    │  │  Manager   │  │   Engine   │  │Manager │  │    │          │
│         │    │  └────────────┘  └────────────┘  └────────┘  │    │          │
│         │    └──────────────────────────────────────────────┘    │          │
│         │                          │                             │          │
│         │    ┌─────────────────────┼──────────────────────────┐  │          │
│         │    │                     ▼                          │  │          │
│         │    │              INFRASTRUCTURE                    │  │          │
│         │    │                                                │  │          │
│         │    │  ┌────────────┐  ┌────────────┐  ┌──────────┐  │  │          │
│         │    │  │   Price    │  │ Volatility │  │  Token   │  │  │          │
│         │    │  │   Oracle   │  │   Oracle   │  │ Registry │  │  │          │
│         │    │  └────────────┘  └────────────┘  └──────────┘  │  │          │
│         │    └────────────────────────────────────────────────┘  │          │
│         │                                                        │          │
│         │    ┌────────────────────────────────────────────────┐  │          │
│         │    │                 GOVERNANCE                     │  │          │
│         │    │ ┌────────────────────────────────────────────┐ │  │          │
│         │    │ │         Options Governance                 │ │  │          │
│         │    │ │  (Access Control, Proposals, Emergency)    │ │  │          │
│         │    │ └────────────────────────────────────────────┘ │  │          │
│         │    └────────────────────────────────────────────────┘  │          │
│         └────────────────────────────────────────────────────────┘          │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Contracts

```json
{
  "settlementToken": "0xb74737f617A7a6aC0699A9c668a23FFFd96f67e4",
  "priceOracle": "0x740e4530CF39803365e180724Fda771325569d4c",
  "volatilityOracle": "0x0ADFb01caF9c561E8ED6E65997214c055037739E",
  "tokenRegistry": "0x2561880e5722801d5F0213B960f9Ea06B1A765fA",
  "collateralManager": "0xFF87f2ECb62274500C36c009bDB2bfB26474422f",
  "optionsEngine": "0xdf87f8dB5F0d153cb47DEbe4e5e1b20D99B537d9",
  "orderBook": "0x51718Fb224deD4cd2E9e3cD41D8c079C34fa551C",
  "settlementEngine": "0x295B43BFfd9BcE12cB6318d13DB1D183ebD2655D",
  "riskManager": "0x75680Ed1A00c6d79c511F3BDaB75c8f3a0cCa0dE",
  "governance": "0xBd3f2e4cAB602D7b0F243B468fE10F51D2a76943",
  "controller": "0x89D8A46098FC85f05a69b3B673F6341B45C5A1AF"
}
```


### Core Contracts

| Contract | Description |
|----------|-------------|
| `OptionsEngine` | Core options logic - creates options, manages positions, calculates pricing & Greeks |
| `OrderBook` | On-chain order book with limit, market, and stop orders |
| `LiquidityPool` | AMM-style liquidity pool for options market making |
| `CollateralManager` | Manages deposits, withdrawals, margin requirements |
| `SettlementEngine` | Handles exercise, assignment, cash/physical settlement |
| `RiskManager` | Position limits, liquidations, circuit breakers, VaR |

### Infrastructure

| Contract | Description |
|----------|-------------|
| `PriceOracle` | Multi-asset price feeds with TWAP, historical data |
| `VolatilityOracle` | Implied volatility surface, term structure |
| `TokenRegistry` | Registry of supported assets (stocks, crypto) |

### Libraries

| Library | Description |
|---------|-------------|
| `OptionsMath` | Black-Scholes pricing, Greeks calculations |
| `DataTypes` | Shared data structures |
| `Errors` | Custom error definitions |

## Features

### Options Trading
- **Option Types**: Calls and Puts
- **Styles**: European and American
- **Settlement**: Cash or Physical delivery
- **Contract Sizes**: Configurable per option

### Pricing & Greeks
- Black-Scholes pricing model
- Full Greeks suite: Delta, Gamma, Theta, Vega, Rho
- Implied volatility surfaces
- Real-time premium calculations

### Order Book
- Limit orders with price-time priority
- Market orders with immediate execution
- Stop and Stop-Limit orders
- Batch order operations
- Order modification and cancellation

### Liquidity Pools
- AMM-style options market making
- Dynamic spread based on utilization
- LP share tokenization
- Fee collection and distribution

### Risk Management
- Position limits per account/asset
- Margin requirements (initial, maintenance, liquidation)
- Portfolio VaR calculations
- Circuit breakers for extreme moves
- Auto-liquidation system

### Oracle System
- Off-chain price push capability
- Signature verification for trustless updates
- TWAP calculations
- Historical volatility
- Deviation thresholds and heartbeats

## Installation

```bash
# Install dependencies
pnpm install

# Compile contracts
pnpm compile

# Run tests
pnpm run test

# Deploy to Paxeer Network
pnpm run deploy
```

## Deployment

### Prerequisites
1. Set up `.env` file:
```env
PRIVATE_KEY=your_private_key
RPC_URL=https://public-rpc.paxeer.app/rpc
ORACLE_ADDRESS=deployed_oracle_address
UPDATE_INTERVAL=60000
```

### Deploy Core Contracts
```bash
npx hardhat run scripts/deploy.js --network paxeer-network
```

### Deploy Liquidity Pool (per asset)
```bash
ASSET_SYMBOL=BTC npx hardhat run scripts/deploy-liquidity-pool.js --network paxeer-network
```

### Start Oracle Service
```bash
node scripts/oracle-service.js
```

## Usage

### Creating an Option
```solidity
// Grant OPERATOR_ROLE first
optionsEngine.createOption(
    btcAssetId,          // Underlying asset
    OptionType.CALL,     // Call option
    OptionStyle.EUROPEAN,// European style
    55000e8,             // Strike price ($55,000)
    expiration,          // Expiration timestamp
    100e8,               // Contract size (100 units)
    SettlementType.CASH, // Cash settlement
    usdcAddress          // Settlement token
);
```

### Placing Orders
```solidity
// Deposit collateral first
collateralManager.deposit(usdcAddress, amount);

// Place limit order
orderBook.placeLimitOrder(
    optionId,
    OrderSide.BUY,
    1000e8,  // Price
    10       // Quantity
);
```

### Exercising Options
```solidity
optionsEngine.exercise(positionId, quantity);
```

## Testing

```bash
# Run all tests
npx hardhat test

# Run specific test
npx hardhat test test/OptionsEngine.test.js

# Run with gas reporting
REPORT_GAS=true npx hardhat test
```

## Security Considerations

1. **Access Control**: All critical functions are role-protected
2. **Upgradeable**: UUPS proxy pattern for upgrades
3. **Pausable**: Emergency pause capability
4. **Reentrancy Guards**: All external functions protected
5. **Oracle Security**: Signature verification, deviation checks

## Gas Optimization

Since Paxeer Network gas costs are not a concern:
- Full on-chain order book
- Extensive event logging
- Comprehensive data storage
- No gas-saving shortcuts that reduce functionality

## License

MIT

## Support

For questions or issues, contact the Paxeer team.
