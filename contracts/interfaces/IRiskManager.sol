// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IRiskManager
 * @notice Interface for risk management and position limits
 */
interface IRiskManager {
    
    struct RiskParameters {
        uint256 maxPositionSize;        // Max position per account
        uint256 maxOpenInterest;        // Max OI per option
        uint256 maxDailyVolume;         // Max daily trading volume
        uint256 concentrationLimit;     // Max % of total OI per account
        uint256 maxLeverage;            // Max leverage ratio
        uint256 marginCallThreshold;    // Margin call level (basis points)
        uint256 liquidationThreshold;   // Auto-liquidation level (basis points)
        uint256 maxSlippage;            // Max allowed slippage (basis points)
    }
    
    struct AccountRisk {
        address account;
        uint256 totalExposure;          // Total notional exposure
        uint256 netDelta;
        uint256 portfolioVar;           // Value at Risk
        uint256 marginUtilization;
        uint256 concentrationScore;
        bool isHighRisk;
        uint256 riskScore;              // 0-1000 scale
    }
    
    struct PositionRisk {
        uint256 positionId;
        uint256 notionalValue;
        int256 delta;
        int256 gamma;
        int256 vega;
        int256 theta;
        uint256 maxLoss;
        uint256 marginRequired;
        bool breachesLimits;
    }
    
    struct SystemRisk {
        uint256 totalOpenInterest;
        uint256 totalNotionalExposure;
        uint256 systemDelta;
        uint256 systemGamma;
        uint256 utilizationRate;
        uint256 concentrationIndex;     // Herfindahl index
        uint256 largestPosition;
        bool circuitBreakerActive;
    }
    
    struct CircuitBreaker {
        uint256 priceChangeThreshold;   // Basis points
        uint256 volumeThreshold;
        uint256 timeWindow;             // Seconds
        uint256 cooldownPeriod;
        bool isActive;
        uint256 triggeredAt;
    }
    
    // Events
    event RiskLimitBreached(
        address indexed account,
        uint256 indexed positionId,
        string limitType,
        uint256 currentValue,
        uint256 limit
    );
    
    event MarginCallTriggered(
        address indexed account,
        uint256 marginLevel,
        uint256 requiredLevel
    );
    
    event LiquidationTriggered(
        address indexed account,
        uint256 indexed positionId,
        uint256 shortfall
    );
    
    event CircuitBreakerTriggered(
        bytes32 indexed assetId,
        string reason,
        uint256 duration
    );
    
    event CircuitBreakerReset(bytes32 indexed assetId);
    event RiskParametersUpdated(bytes32 indexed assetId);
    event AccountFlagged(address indexed account, string reason);
    
    // Risk assessment
    function assessAccountRisk(address account) external view returns (AccountRisk memory);
    function assessPositionRisk(uint256 positionId) external view returns (PositionRisk memory);
    function assessSystemRisk() external view returns (SystemRisk memory);
    function calculatePortfolioVaR(address account, uint256 confidence) external view returns (uint256);
    
    // Pre-trade checks
    function validateTrade(
        address account,
        uint256 optionId,
        int256 quantity,
        uint256 price
    ) external view returns (bool allowed, string memory reason);
    
    function checkPositionLimits(
        address account,
        uint256 optionId,
        int256 newQuantity
    ) external view returns (bool withinLimits);
    
    function checkMarginRequirement(
        address account,
        uint256 additionalMargin
    ) external view returns (bool sufficient);
    
    // Position limits
    function getPositionLimit(address account, bytes32 assetId) external view returns (uint256);
    function setPositionLimit(address account, bytes32 assetId, uint256 limit) external;
    function getRemainingCapacity(address account, bytes32 assetId) external view returns (uint256);
    
    // Liquidation
    function getLiquidatablePositions() external view returns (uint256[] memory positionIds);
    function getMarginCallAccounts() external view returns (address[] memory accounts);
    function triggerLiquidation(address account, uint256 positionId) external;
    function batchLiquidate(uint256[] calldata positionIds) external;
    
    // Circuit breakers
    function checkCircuitBreaker(bytes32 assetId) external view returns (bool active);
    function triggerCircuitBreaker(bytes32 assetId, string calldata reason) external;
    function resetCircuitBreaker(bytes32 assetId) external;
    function getCircuitBreakerStatus(bytes32 assetId) external view returns (CircuitBreaker memory);
    
    // Risk parameters
    function getRiskParameters(bytes32 assetId) external view returns (RiskParameters memory);
    function setRiskParameters(bytes32 assetId, RiskParameters calldata params) external;
    function getGlobalRiskParameters() external view returns (RiskParameters memory);
    
    // Greeks aggregation
    function getAccountGreeks(address account) external view returns (
        int256 totalDelta,
        int256 totalGamma,
        int256 totalTheta,
        int256 totalVega
    );
    
    function getSystemGreeks() external view returns (
        int256 totalDelta,
        int256 totalGamma,
        int256 totalTheta,
        int256 totalVega
    );
}
