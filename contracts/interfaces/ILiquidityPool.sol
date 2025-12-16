// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ILiquidityPool
 * @notice Interface for options liquidity pools and AMM market making
 */
interface ILiquidityPool {
    
    struct PoolConfig {
        bytes32 underlyingAsset;
        address settlementToken;
        uint256 minLiquidity;
        uint256 maxUtilization;     // Basis points
        uint256 baseFee;            // Basis points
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
    
    struct PoolExposure {
        int256 netDelta;
        int256 netGamma;
        int256 netVega;
        int256 netTheta;
        uint256 maxLoss;
    }
    
    // Events
    event LiquidityAdded(
        address indexed provider,
        uint256 indexed positionId,
        uint256 amount,
        uint256 shares
    );
    
    event LiquidityRemoved(
        address indexed provider,
        uint256 indexed positionId,
        uint256 amount,
        uint256 shares
    );
    
    event OptionSold(
        uint256 indexed optionId,
        address indexed buyer,
        uint256 quantity,
        uint256 premium,
        uint256 fee
    );
    
    event OptionBought(
        uint256 indexed optionId,
        address indexed seller,
        uint256 quantity,
        uint256 premium
    );
    
    event PoolRebalanced(
        bytes32 indexed assetId,
        int256 deltaAdjustment,
        uint256 timestamp
    );
    
    event FeesCollected(uint256 amount, uint256 timestamp);
    event PoolConfigUpdated(bytes32 indexed assetId);
    
    // Liquidity provision
    function addLiquidity(uint256 amount, uint256 lockPeriod) external returns (uint256 positionId, uint256 shares);
    function removeLiquidity(uint256 positionId, uint256 shares) external returns (uint256 amount);
    function claimRewards(uint256 positionId) external returns (uint256 rewards);
    
    // Trading against pool
    function buyFromPool(
        uint256 optionId,
        uint256 quantity,
        uint256 maxPremium
    ) external returns (uint256 premium, uint256 fee);
    
    function sellToPool(
        uint256 optionId,
        uint256 quantity,
        uint256 minPremium
    ) external returns (uint256 premium);
    
    // Quote functions
    function quoteBuy(uint256 optionId, uint256 quantity) external view returns (uint256 premium, uint256 fee);
    function quoteSell(uint256 optionId, uint256 quantity) external view returns (uint256 premium);
    
    // Pool state queries
    function getPoolState() external view returns (PoolState memory);
    function getPoolConfig() external view returns (PoolConfig memory);
    function getPoolExposure() external view returns (PoolExposure memory);
    function getLiquidityPosition(uint256 positionId) external view returns (LiquidityPosition memory);
    function getProviderPositions(address provider) external view returns (LiquidityPosition[] memory);
    
    // Share calculations
    function getSharePrice() external view returns (uint256);
    function sharesToAmount(uint256 shares) external view returns (uint256);
    function amountToShares(uint256 amount) external view returns (uint256);
    
    // Risk management
    function getUtilizationRate() external view returns (uint256);
    function getAvailableCapacity(uint256 optionId) external view returns (uint256);
    function rebalance() external;
    function hedgeDelta() external;
}
