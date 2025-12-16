// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../interfaces/IRiskManager.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/IOracle.sol";
import "../interfaces/ICollateralManager.sol";
import "../libraries/Errors.sol";

/**
 * @title RiskManager
 * @notice Risk management system for position limits, liquidations, and circuit breakers
 */
contract RiskManager is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    UUPSUpgradeable,
    IRiskManager 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant LIQUIDATOR_ROLE = keccak256("LIQUIDATOR_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    IOptionsEngine public optionsEngine;
    IOracle public priceOracle;
    ICollateralManager public collateralManager;
    
    // Risk parameters per asset
    mapping(bytes32 => RiskParameters) private _riskParams;
    RiskParameters private _globalRiskParams;
    
    // Circuit breakers per asset
    mapping(bytes32 => CircuitBreaker) private _circuitBreakers;
    
    // Account risk tracking
    mapping(address => bool) private _flaggedAccounts;
    mapping(address => uint256) private _accountRiskScores;
    
    // Position limits per account per asset
    mapping(address => mapping(bytes32 => uint256)) private _customPositionLimits;
    
    // Liquidation queue
    address[] private _liquidationQueue;
    mapping(address => bool) private _inLiquidationQueue;
    
    // Price tracking for circuit breakers
    mapping(bytes32 => uint256) private _lastPrice;
    mapping(bytes32 => uint256) private _lastPriceTimestamp;
    mapping(bytes32 => uint256) private _periodVolume;
    mapping(bytes32 => uint256) private _periodVolumeTimestamp;
    
    // System-wide tracking
    uint256 private _totalSystemExposure;
    int256 private _systemDelta;
    int256 private _systemGamma;
    int256 private _systemTheta;
    int256 private _systemVega;
    
    // VaR parameters
    uint256 public varConfidenceLevel; // Basis points (e.g., 9900 = 99%)
    uint256 public varLookbackPeriod;
    
    event AccountRiskScoreUpdated(address indexed account, uint256 newScore);
    event PositionLimitUpdated(address indexed account, bytes32 indexed assetId, uint256 newLimit);
    event SystemRiskUpdated(uint256 totalExposure, int256 systemDelta);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(
        address admin,
        address _optionsEngine,
        address _priceOracle,
        address _collateralManager
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(LIQUIDATOR_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        optionsEngine = IOptionsEngine(_optionsEngine);
        priceOracle = IOracle(_priceOracle);
        collateralManager = ICollateralManager(_collateralManager);
        
        // Default global risk parameters
        _globalRiskParams = RiskParameters({
            maxPositionSize: 10000e8,
            maxOpenInterest: 100000e8,
            maxDailyVolume: 1000000e8,
            concentrationLimit: 1000, // 10%
            maxLeverage: 1000, // 10x
            marginCallThreshold: 1500, // 15%
            liquidationThreshold: 1000, // 10%
            maxSlippage: 500 // 5%
        });
        
        varConfidenceLevel = 9900; // 99%
        varLookbackPeriod = 30 days;
    }
    
    // ============ Risk Assessment ============
    
    function assessAccountRisk(address account) external view override returns (AccountRisk memory) {
        IOptionsEngine.OptionPosition[] memory positions = optionsEngine.getPositionsByHolder(account);
        
        uint256 totalExposure = 0;
        int256 netDelta = 0;
        
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].quantity != 0) {
                IOptionsEngine.Option memory option = optionsEngine.getOption(positions[i].optionId);
                (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
                
                uint256 positionNotional = (price * _abs(positions[i].quantity) * option.contractSize) / 1e16;
                totalExposure += positionNotional;
                
                (int256 delta,,,,) = optionsEngine.getOptionGreeks(positions[i].optionId);
                netDelta += (delta * positions[i].quantity) / 1e18;
            }
        }
        
        uint256 collateralValue = collateralManager.getTotalCollateralValue(account);
        uint256 marginUtil = collateralValue > 0 ? (totalExposure * 10000) / collateralValue : 0;
        
        uint256 riskScore = _calculateRiskScore(totalExposure, marginUtil, uint256(_abs(netDelta)));
        
        return AccountRisk({
            account: account,
            totalExposure: totalExposure,
            netDelta: uint256(_abs(netDelta)),
            portfolioVar: calculatePortfolioVaR(account, varConfidenceLevel),
            marginUtilization: marginUtil,
            concentrationScore: _calculateConcentration(positions),
            isHighRisk: riskScore > 800,
            riskScore: riskScore
        });
    }
    
    function assessPositionRisk(uint256 positionId) external view override returns (PositionRisk memory) {
        IOptionsEngine.OptionPosition memory position = optionsEngine.getPosition(positionId);
        IOptionsEngine.Option memory option = optionsEngine.getOption(position.optionId);
        
        (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
        uint256 notionalValue = (price * _abs(position.quantity) * option.contractSize) / 1e16;
        
        (int256 delta, int256 gamma, int256 theta, int256 vega,) = optionsEngine.getOptionGreeks(position.optionId);
        
        // Scale Greeks by position size
        int256 qty = position.quantity;
        delta = (delta * qty) / 1e18;
        gamma = (gamma * qty) / 1e18;
        theta = (theta * qty) / 1e18;
        vega = (vega * qty) / 1e18;
        
        // Calculate max loss (simplified)
        uint256 maxLoss = position.quantity > 0 
            ? position.collateralAmount  // Long: max loss is premium paid
            : notionalValue;             // Short: max loss is theoretically unlimited, use notional
        
        // Check limits
        RiskParameters storage params = _riskParams[option.underlyingAsset];
        if (params.maxPositionSize == 0) params = _globalRiskParams;
        
        bool breaches = _abs(position.quantity) > params.maxPositionSize;
        
        return PositionRisk({
            positionId: positionId,
            notionalValue: notionalValue,
            delta: delta,
            gamma: gamma,
            vega: vega,
            theta: theta,
            maxLoss: maxLoss,
            marginRequired: _calculateMarginRequired(position, option),
            breachesLimits: breaches
        });
    }
    
    function assessSystemRisk() external view override returns (SystemRisk memory) {
        return SystemRisk({
            totalOpenInterest: _getTotalOpenInterest(),
            totalNotionalExposure: _totalSystemExposure,
            systemDelta: uint256(_abs(_systemDelta)),
            systemGamma: uint256(_abs(_systemGamma)),
            utilizationRate: _calculateSystemUtilization(),
            concentrationIndex: _calculateHerfindahlIndex(),
            largestPosition: _getLargestPosition(),
            circuitBreakerActive: _isAnyCircuitBreakerActive()
        });
    }
    
    function calculatePortfolioVaR(address account, uint256 confidence) public view override returns (uint256) {
        IOptionsEngine.OptionPosition[] memory positions = optionsEngine.getPositionsByHolder(account);
        
        if (positions.length == 0) return 0;
        
        uint256 totalExposure = 0;
        uint256 weightedVolatility = 0;
        
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].quantity != 0) {
                IOptionsEngine.Option memory option = optionsEngine.getOption(positions[i].optionId);
                (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
                
                uint256 positionValue = (price * _abs(positions[i].quantity) * option.contractSize) / 1e16;
                totalExposure += positionValue;
                
                uint256 vol = priceOracle.getHistoricalVolatility(option.underlyingAsset, varLookbackPeriod);
                weightedVolatility += (positionValue * vol);
            }
        }
        
        if (totalExposure == 0) return 0;
        
        uint256 avgVolatility = weightedVolatility / totalExposure;
        
        // Z-score for confidence level (simplified)
        uint256 zScore = confidence >= 9900 ? 233 : confidence >= 9500 ? 165 : 128; // *100
        
        // VaR = Portfolio Value * Volatility * Z-score * sqrt(time)
        // Assuming 1-day VaR
        return (totalExposure * avgVolatility * zScore) / (1e18 * 100);
    }
    
    function _calculateRiskScore(
        uint256 exposure,
        uint256 marginUtil,
        uint256 deltaExposure
    ) internal pure returns (uint256) {
        // Score from 0-1000
        uint256 exposureScore = exposure > 1e24 ? 400 : (exposure * 400) / 1e24;
        uint256 marginScore = marginUtil > 10000 ? 400 : (marginUtil * 400) / 10000;
        uint256 deltaScore = deltaExposure > 1e20 ? 200 : (deltaExposure * 200) / 1e20;
        
        return exposureScore + marginScore + deltaScore;
    }
    
    function _calculateConcentration(IOptionsEngine.OptionPosition[] memory positions) internal pure returns (uint256) {
        if (positions.length == 0) return 0;
        
        uint256 total = 0;
        uint256 sumSquares = 0;
        
        for (uint256 i = 0; i < positions.length; i++) {
            uint256 absQty = _abs(positions[i].quantity);
            total += absQty;
            sumSquares += absQty * absQty;
        }
        
        if (total == 0) return 0;
        
        // Herfindahl index
        return (sumSquares * 10000) / (total * total);
    }
    
    function _calculateMarginRequired(
        IOptionsEngine.OptionPosition memory position,
        IOptionsEngine.Option memory option
    ) internal view returns (uint256) {
        (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
        uint256 notional = (price * _abs(position.quantity) * option.contractSize) / 1e16;
        
        RiskParameters storage params = _riskParams[option.underlyingAsset];
        uint256 marginRate = params.marginCallThreshold > 0 
            ? params.marginCallThreshold 
            : _globalRiskParams.marginCallThreshold;
        
        return (notional * marginRate) / 10000;
    }
    
    // ============ Pre-Trade Validation ============
    
    function validateTrade(
        address account,
        uint256 optionId,
        int256 quantity,
        uint256 price
    ) external view override returns (bool allowed, string memory reason) {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        
        // Check circuit breaker
        if (_circuitBreakers[option.underlyingAsset].isActive) {
            return (false, "Circuit breaker active");
        }
        
        // Check flagged account
        if (_flaggedAccounts[account]) {
            return (false, "Account flagged");
        }
        
        // Check position limits
        if (!checkPositionLimits(account, optionId, quantity)) {
            return (false, "Position limit exceeded");
        }
        
        // Check margin
        uint256 requiredMargin = _estimateMarginForTrade(option, quantity, price);
        if (!checkMarginRequirement(account, requiredMargin)) {
            return (false, "Insufficient margin");
        }
        
        // Check slippage
        RiskParameters storage params = _riskParams[option.underlyingAsset];
        uint256 maxSlippage = params.maxSlippage > 0 ? params.maxSlippage : _globalRiskParams.maxSlippage;
        
        uint256 fairPrice = optionsEngine.calculatePremium(optionId);
        uint256 slippage = price > fairPrice 
            ? ((price - fairPrice) * 10000) / fairPrice
            : ((fairPrice - price) * 10000) / fairPrice;
        
        if (slippage > maxSlippage) {
            return (false, "Slippage exceeded");
        }
        
        return (true, "");
    }
    
    function checkPositionLimits(
        address account,
        uint256 optionId,
        int256 newQuantity
    ) public view override returns (bool withinLimits) {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        IOptionsEngine.OptionPosition[] memory positions = optionsEngine.getPositionsByHolder(account);
        
        int256 currentPosition = 0;
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].optionId == optionId) {
                currentPosition = positions[i].quantity;
                break;
            }
        }
        
        int256 newTotal = currentPosition + newQuantity;
        
        // Check custom limit first
        uint256 customLimit = _customPositionLimits[account][option.underlyingAsset];
        if (customLimit > 0) {
            return _abs(newTotal) <= customLimit;
        }
        
        // Check asset-specific limit
        RiskParameters storage params = _riskParams[option.underlyingAsset];
        uint256 limit = params.maxPositionSize > 0 ? params.maxPositionSize : _globalRiskParams.maxPositionSize;
        
        return _abs(newTotal) <= limit;
    }
    
    function checkMarginRequirement(
        address account,
        uint256 additionalMargin
    ) public view override returns (bool sufficient) {
        uint256 available = collateralManager.getAvailableCollateral(account);
        return available >= additionalMargin;
    }
    
    function _estimateMarginForTrade(
        IOptionsEngine.Option memory option,
        int256 quantity,
        uint256 price
    ) internal view returns (uint256) {
        (uint256 spotPrice,) = priceOracle.getPrice(option.underlyingAsset);
        uint256 notional = (spotPrice * _abs(quantity) * option.contractSize) / 1e16;
        
        if (quantity > 0) {
            // Long position - need premium
            return (price * uint256(quantity) * option.contractSize) / 1e16;
        } else {
            // Short position - need margin
            return (notional * _globalRiskParams.marginCallThreshold) / 10000;
        }
    }
    
    // ============ Position Limits ============
    
    function getPositionLimit(address account, bytes32 assetId) external view override returns (uint256) {
        uint256 customLimit = _customPositionLimits[account][assetId];
        if (customLimit > 0) return customLimit;
        
        RiskParameters storage params = _riskParams[assetId];
        return params.maxPositionSize > 0 ? params.maxPositionSize : _globalRiskParams.maxPositionSize;
    }
    
    function setPositionLimit(
        address account,
        bytes32 assetId,
        uint256 limit
    ) external override onlyRole(ADMIN_ROLE) {
        _customPositionLimits[account][assetId] = limit;
        emit PositionLimitUpdated(account, assetId, limit);
    }
    
    function getRemainingCapacity(address account, bytes32 assetId) external view override returns (uint256) {
        uint256 limit = this.getPositionLimit(account, assetId);
        
        IOptionsEngine.OptionPosition[] memory positions = optionsEngine.getPositionsByHolder(account);
        uint256 currentExposure = 0;
        
        for (uint256 i = 0; i < positions.length; i++) {
            IOptionsEngine.Option memory option = optionsEngine.getOption(positions[i].optionId);
            if (option.underlyingAsset == assetId) {
                currentExposure += _abs(positions[i].quantity);
            }
        }
        
        return limit > currentExposure ? limit - currentExposure : 0;
    }
    
    // ============ Liquidation ============
    
    function getLiquidatablePositions() external view override returns (uint256[] memory positionIds) {
        // This would iterate through positions and check margin levels
        // For gas efficiency, this is typically done off-chain
        return new uint256[](0);
    }
    
    function getMarginCallAccounts() external view override returns (address[] memory accounts) {
        return _liquidationQueue;
    }
    
    function triggerLiquidation(address account, uint256 positionId) external override onlyRole(LIQUIDATOR_ROLE) {
        if (!collateralManager.isLiquidatable(account)) revert Errors.NotLiquidatable();
        
        collateralManager.liquidate(account, positionId);
        
        emit LiquidationTriggered(account, positionId, 0);
    }
    
    function batchLiquidate(uint256[] calldata positionIds) external override onlyRole(LIQUIDATOR_ROLE) {
        for (uint256 i = 0; i < positionIds.length; i++) {
            IOptionsEngine.OptionPosition memory position = optionsEngine.getPosition(positionIds[i]);
            if (collateralManager.isLiquidatable(position.holder)) {
                try collateralManager.liquidate(position.holder, positionIds[i]) {} catch {}
            }
        }
    }
    
    function addToLiquidationQueue(address account) external onlyRole(OPERATOR_ROLE) {
        if (!_inLiquidationQueue[account]) {
            _liquidationQueue.push(account);
            _inLiquidationQueue[account] = true;
            emit MarginCallTriggered(account, 0, 0);
        }
    }
    
    function removeFromLiquidationQueue(address account) external onlyRole(OPERATOR_ROLE) {
        if (_inLiquidationQueue[account]) {
            _inLiquidationQueue[account] = false;
            // Remove from array (gas intensive but acceptable)
            for (uint256 i = 0; i < _liquidationQueue.length; i++) {
                if (_liquidationQueue[i] == account) {
                    _liquidationQueue[i] = _liquidationQueue[_liquidationQueue.length - 1];
                    _liquidationQueue.pop();
                    break;
                }
            }
        }
    }
    
    // ============ Circuit Breakers ============
    
    function checkCircuitBreaker(bytes32 assetId) external view override returns (bool active) {
        return _circuitBreakers[assetId].isActive;
    }
    
    function triggerCircuitBreaker(bytes32 assetId, string calldata reason) external override onlyRole(OPERATOR_ROLE) {
        CircuitBreaker storage cb = _circuitBreakers[assetId];
        cb.isActive = true;
        cb.triggeredAt = block.timestamp;
        
        emit CircuitBreakerTriggered(assetId, reason, cb.cooldownPeriod);
    }
    
    function resetCircuitBreaker(bytes32 assetId) external override onlyRole(ADMIN_ROLE) {
        CircuitBreaker storage cb = _circuitBreakers[assetId];
        require(block.timestamp >= cb.triggeredAt + cb.cooldownPeriod, "Cooldown not elapsed");
        cb.isActive = false;
        
        emit CircuitBreakerReset(assetId);
    }
    
    function getCircuitBreakerStatus(bytes32 assetId) external view override returns (CircuitBreaker memory) {
        return _circuitBreakers[assetId];
    }
    
    function updatePriceForCircuitBreaker(bytes32 assetId, uint256 newPrice) external onlyRole(OPERATOR_ROLE) {
        CircuitBreaker storage cb = _circuitBreakers[assetId];
        
        if (_lastPrice[assetId] > 0 && cb.priceChangeThreshold > 0) {
            uint256 priceChange = newPrice > _lastPrice[assetId]
                ? ((newPrice - _lastPrice[assetId]) * 10000) / _lastPrice[assetId]
                : ((_lastPrice[assetId] - newPrice) * 10000) / _lastPrice[assetId];
            
            if (priceChange >= cb.priceChangeThreshold) {
                cb.isActive = true;
                cb.triggeredAt = block.timestamp;
                emit CircuitBreakerTriggered(assetId, "Price change threshold", cb.cooldownPeriod);
            }
        }
        
        _lastPrice[assetId] = newPrice;
        _lastPriceTimestamp[assetId] = block.timestamp;
    }
    
    // ============ Risk Parameters ============
    
    function getRiskParameters(bytes32 assetId) external view override returns (RiskParameters memory) {
        RiskParameters storage params = _riskParams[assetId];
        if (params.maxPositionSize == 0) return _globalRiskParams;
        return params;
    }
    
    function setRiskParameters(bytes32 assetId, RiskParameters calldata params) external override onlyRole(ADMIN_ROLE) {
        _riskParams[assetId] = params;
        emit RiskParametersUpdated(assetId);
    }
    
    function getGlobalRiskParameters() external view override returns (RiskParameters memory) {
        return _globalRiskParams;
    }
    
    function setGlobalRiskParameters(RiskParameters calldata params) external onlyRole(ADMIN_ROLE) {
        _globalRiskParams = params;
    }
    
    function setCircuitBreakerParams(
        bytes32 assetId,
        uint256 priceChangeThreshold,
        uint256 volumeThreshold,
        uint256 timeWindow,
        uint256 cooldownPeriod
    ) external onlyRole(ADMIN_ROLE) {
        _circuitBreakers[assetId] = CircuitBreaker({
            priceChangeThreshold: priceChangeThreshold,
            volumeThreshold: volumeThreshold,
            timeWindow: timeWindow,
            cooldownPeriod: cooldownPeriod,
            isActive: false,
            triggeredAt: 0
        });
    }
    
    // ============ Greeks Aggregation ============
    
    function getAccountGreeks(address account) external view override returns (
        int256 totalDelta,
        int256 totalGamma,
        int256 totalTheta,
        int256 totalVega
    ) {
        IOptionsEngine.OptionPosition[] memory positions = optionsEngine.getPositionsByHolder(account);
        
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].quantity != 0) {
                (int256 delta, int256 gamma, int256 theta, int256 vega,) = 
                    optionsEngine.getOptionGreeks(positions[i].optionId);
                
                int256 qty = positions[i].quantity;
                totalDelta += (delta * qty) / 1e18;
                totalGamma += (gamma * qty) / 1e18;
                totalTheta += (theta * qty) / 1e18;
                totalVega += (vega * qty) / 1e18;
            }
        }
    }
    
    function getSystemGreeks() external view override returns (
        int256 totalDelta,
        int256 totalGamma,
        int256 totalTheta,
        int256 totalVega
    ) {
        return (_systemDelta, _systemGamma, _systemTheta, _systemVega);
    }
    
    function updateSystemGreeks(
        int256 deltaDelta,
        int256 deltaGamma,
        int256 deltaTheta,
        int256 deltaVega
    ) external onlyRole(OPERATOR_ROLE) {
        _systemDelta += deltaDelta;
        _systemGamma += deltaGamma;
        _systemTheta += deltaTheta;
        _systemVega += deltaVega;
        
        emit SystemRiskUpdated(_totalSystemExposure, _systemDelta);
    }
    
    // ============ Internal Helpers ============
    
    function _abs(int256 x) internal pure returns (uint256) {
        return x >= 0 ? uint256(x) : uint256(-x);
    }
    
    function _getTotalOpenInterest() internal view returns (uint256) {
        // Would aggregate from options engine
        return 0;
    }
    
    function _calculateSystemUtilization() internal view returns (uint256) {
        // Calculate based on locked collateral vs total
        return 0;
    }
    
    function _calculateHerfindahlIndex() internal view returns (uint256) {
        // Concentration index calculation
        return 0;
    }
    
    function _getLargestPosition() internal view returns (uint256) {
        return 0;
    }
    
    function _isAnyCircuitBreakerActive() internal view returns (bool) {
        // Check all circuit breakers
        return false;
    }
    
    // ============ Admin ============
    
    function flagAccount(address account, string calldata reason) external onlyRole(OPERATOR_ROLE) {
        _flaggedAccounts[account] = true;
        emit AccountFlagged(account, reason);
    }
    
    function unflagAccount(address account) external onlyRole(ADMIN_ROLE) {
        _flaggedAccounts[account] = false;
    }
    
    function setVaRParams(uint256 confidence, uint256 lookback) external onlyRole(ADMIN_ROLE) {
        varConfidenceLevel = confidence;
        varLookbackPeriod = lookback;
    }
    
    function pause() external onlyRole(ADMIN_ROLE) { _pause(); }
    function unpause() external onlyRole(ADMIN_ROLE) { _unpause(); }
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
