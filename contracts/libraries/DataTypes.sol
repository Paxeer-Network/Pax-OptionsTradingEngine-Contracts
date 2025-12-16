// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title DataTypes
 * @notice Shared data structures used across the options trading system
 */
library DataTypes {
    
    // ============ Enums ============
    
    enum OptionType { CALL, PUT }
    enum OptionStyle { EUROPEAN, AMERICAN }
    enum OptionState { ACTIVE, EXERCISED, EXPIRED, CANCELLED }
    enum SettlementType { CASH, PHYSICAL }
    
    enum OrderType { MARKET, LIMIT, STOP, STOP_LIMIT }
    enum OrderSide { BUY, SELL }
    enum OrderStatus { OPEN, PARTIALLY_FILLED, FILLED, CANCELLED, EXPIRED }
    enum TimeInForce { GTC, IOC, FOK, GTD }
    
    enum AssetClass { CRYPTO, STOCK, INDEX, COMMODITY, FOREX, ETF }
    enum TradingStatus { ACTIVE, HALTED, DELISTED, PENDING }
    
    // ============ Core Option Structures ============
    
    struct Option {
        uint256 optionId;
        bytes32 underlyingAsset;
        OptionType optionType;
        OptionStyle style;
        uint256 strikePrice;        // 8 decimals
        uint256 expiration;
        uint256 contractSize;
        uint256 premium;            // 8 decimals
        SettlementType settlement;
        address settlementToken;
        OptionState state;
        uint256 createdAt;
        bytes32 seriesId;
    }
    
    struct OptionPosition {
        uint256 positionId;
        uint256 optionId;
        address holder;
        int256 quantity;            // Positive = long, negative = short
        uint256 collateralAmount;
        uint256 averagePrice;
        uint256 openedAt;
        uint256 lastUpdatedAt;
    }
    
    struct OptionSeries {
        bytes32 seriesId;
        bytes32 underlyingAsset;
        uint256 expiration;
        uint256[] strikes;
        bool isActive;
    }
    
    struct Greeks {
        int256 delta;               // -1e18 to 1e18
        int256 gamma;               // 18 decimals
        int256 theta;               // Per day, 18 decimals
        int256 vega;                // 18 decimals
        int256 rho;                 // 18 decimals
    }
    
    // ============ Order Structures ============
    
    struct Order {
        uint256 orderId;
        uint256 optionId;
        address trader;
        OrderType orderType;
        OrderSide side;
        uint256 price;
        uint256 quantity;
        uint256 filledQuantity;
        uint256 stopPrice;
        TimeInForce timeInForce;
        uint256 expiration;
        OrderStatus status;
        uint256 createdAt;
        uint256 updatedAt;
    }
    
    struct Trade {
        uint256 tradeId;
        uint256 optionId;
        uint256 buyOrderId;
        uint256 sellOrderId;
        address buyer;
        address seller;
        uint256 price;
        uint256 quantity;
        uint256 timestamp;
        bytes32 tradeHash;
    }
    
    // ============ Asset Structures ============
    
    struct TokenInfo {
        bytes32 assetId;
        address tokenAddress;
        string symbol;
        string name;
        AssetClass assetClass;
        uint8 decimals;
        TradingStatus status;
        uint256 minTradeSize;
        uint256 maxPositionSize;
        uint256 tickSize;
        uint256 contractMultiplier;
        bytes32 oracleId;
        bool isMarginable;
        uint256 marginRequirement;
        uint256 listingDate;
        string market;
    }
    
    // ============ Price Structures ============
    
    struct PriceData {
        uint256 price;              // 8 decimals
        uint256 timestamp;
        uint256 confidence;         // Basis points
        bool isValid;
    }
    
    struct PriceUpdate {
        bytes32 assetId;
        uint256 price;
        uint256 timestamp;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }
    
    // ============ Collateral Structures ============
    
    struct CollateralConfig {
        address token;
        uint256 haircut;            // Basis points
        uint256 maxUtilization;     // Basis points
        bool isAccepted;
        uint8 decimals;
    }
    
    struct MarginRequirement {
        uint256 initialMargin;      // Basis points
        uint256 maintenanceMargin;  // Basis points
        uint256 liquidationMargin;  // Basis points
    }
    
    // ============ Risk Structures ============
    
    struct RiskParameters {
        uint256 maxPositionSize;
        uint256 maxOpenInterest;
        uint256 maxDailyVolume;
        uint256 concentrationLimit;
        uint256 maxLeverage;
        uint256 marginCallThreshold;
        uint256 liquidationThreshold;
        uint256 maxSlippage;
    }
    
    struct CircuitBreaker {
        uint256 priceChangeThreshold;
        uint256 volumeThreshold;
        uint256 timeWindow;
        uint256 cooldownPeriod;
        bool isActive;
        uint256 triggeredAt;
    }
    
    // ============ Settlement Structures ============
    
    struct SettlementRecord {
        uint256 settlementId;
        uint256 optionId;
        uint256 positionId;
        address holder;
        address writer;
        uint256 quantity;
        uint256 settlementPrice;
        uint256 payoutAmount;
        address payoutToken;
        uint8 status;               // SettlementStatus
        uint256 settledAt;
        bytes32 settlementHash;
    }
    
    // ============ Pool Structures ============
    
    struct PoolConfig {
        bytes32 underlyingAsset;
        address settlementToken;
        uint256 minLiquidity;
        uint256 maxUtilization;
        uint256 baseFee;
        uint256 dynamicFeeMultiplier;
        bool isActive;
    }
    
    struct LiquidityPosition {
        uint256 positionId;
        address provider;
        uint256 shares;
        uint256 depositedAmount;
        uint256 entrySharePrice;
        uint256 depositedAt;
        uint256 lockUntil;
    }
    
    struct PoolState {
        uint256 totalLiquidity;
        uint256 availableLiquidity;
        uint256 lockedLiquidity;
        uint256 totalShares;
        uint256 sharePrice;
        uint256 utilizationRate;
        int256 unrealizedPnL;
        uint256 collectedFees;
    }
}
