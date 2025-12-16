// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "../interfaces/ILiquidityPool.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/IOracle.sol";
import "../libraries/OptionsMath.sol";
import "../libraries/Errors.sol";

/**
 * @title LiquidityPool
 * @notice AMM-style liquidity pool for options market making
 */
contract LiquidityPool is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    ILiquidityPool 
{
    using SafeERC20 for IERC20;
    using OptionsMath for uint256;
    
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant HEDGER_ROLE = keccak256("HEDGER_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    IOptionsEngine public optionsEngine;
    IOracle public priceOracle;
    
    PoolConfig private _poolConfig;
    PoolState private _poolState;
    
    mapping(uint256 => LiquidityPosition) private _positions;
    mapping(address => uint256[]) private _providerPositions;
    uint256 private _positionIdCounter;
    
    // Pool exposure tracking
    mapping(uint256 => int256) private _optionExposure; // optionId => net contracts sold
    int256 private _netDelta;
    int256 private _netGamma;
    int256 private _netVega;
    int256 private _netTheta;
    
    // Fee tracking
    uint256 public totalFeesCollected;
    uint256 public pendingFees;
    
    // Risk parameters
    uint256 public maxExposurePerOption;
    uint256 public maxTotalExposure;
    uint256 public minLockPeriod;
    uint256 public maxLockPeriod;
    
    // Pricing adjustments
    uint256 public spreadMultiplier; // Basis points
    uint256 public utilizationMultiplier;
    
    event ExposureUpdated(uint256 indexed optionId, int256 newExposure);
    event GreeksUpdated(int256 delta, int256 gamma, int256 vega, int256 theta);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(
        address admin,
        address _optionsEngine,
        address _priceOracle,
        bytes32 underlyingAsset,
        address settlementToken
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(HEDGER_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        optionsEngine = IOptionsEngine(_optionsEngine);
        priceOracle = IOracle(_priceOracle);
        
        _poolConfig = PoolConfig({
            underlyingAsset: underlyingAsset,
            settlementToken: settlementToken,
            minLiquidity: 1000e18,
            maxUtilization: 8000, // 80%
            baseFee: 30, // 0.3%
            dynamicFeeMultiplier: 100,
            isActive: true
        });
        
        _poolState = PoolState({
            totalLiquidity: 0,
            availableLiquidity: 0,
            lockedLiquidity: 0,
            totalShares: 0,
            sharePrice: 1e18,
            utilizationRate: 0,
            unrealizedPnL: 0,
            collectedFees: 0
        });
        
        maxExposurePerOption = 1000;
        maxTotalExposure = 10000;
        minLockPeriod = 7 days;
        maxLockPeriod = 365 days;
        spreadMultiplier = 100; // 1%
        utilizationMultiplier = 50;
        _positionIdCounter = 1;
    }
    
    // ============ Liquidity Provision ============
    
    function addLiquidity(
        uint256 amount,
        uint256 lockPeriod
    ) external override nonReentrant whenNotPaused returns (uint256 positionId, uint256 shares) {
        if (amount == 0) revert Errors.ZeroAmount();
        if (lockPeriod < minLockPeriod || lockPeriod > maxLockPeriod) revert Errors.InvalidParameter();
        
        IERC20(_poolConfig.settlementToken).safeTransferFrom(msg.sender, address(this), amount);
        
        shares = amountToShares(amount);
        positionId = _positionIdCounter++;
        
        _positions[positionId] = LiquidityPosition({
            positionId: positionId,
            provider: msg.sender,
            shares: shares,
            depositedAmount: amount,
            entrySharePrice: _poolState.sharePrice,
            depositedAt: block.timestamp,
            lockUntil: block.timestamp + lockPeriod
        });
        
        _providerPositions[msg.sender].push(positionId);
        
        _poolState.totalLiquidity += amount;
        _poolState.availableLiquidity += amount;
        _poolState.totalShares += shares;
        _updateSharePrice();
        
        emit LiquidityAdded(msg.sender, positionId, amount, shares);
    }
    
    function removeLiquidity(
        uint256 positionId,
        uint256 sharesToRemove
    ) external override nonReentrant whenNotPaused returns (uint256 amount) {
        LiquidityPosition storage position = _positions[positionId];
        if (position.positionId == 0) revert Errors.PositionNotFound();
        if (position.provider != msg.sender) revert Errors.NotPositionHolder();
        if (block.timestamp < position.lockUntil) revert Errors.PositionNotUnlocked();
        if (sharesToRemove > position.shares) revert Errors.InvalidShareAmount();
        
        amount = sharesToAmount(sharesToRemove);
        
        if (amount > _poolState.availableLiquidity) revert Errors.InsufficientPoolLiquidity();
        
        position.shares -= sharesToRemove;
        _poolState.totalShares -= sharesToRemove;
        _poolState.totalLiquidity -= amount;
        _poolState.availableLiquidity -= amount;
        _updateSharePrice();
        
        IERC20(_poolConfig.settlementToken).safeTransfer(msg.sender, amount);
        
        emit LiquidityRemoved(msg.sender, positionId, amount, sharesToRemove);
    }
    
    function claimRewards(uint256 positionId) external override nonReentrant returns (uint256 rewards) {
        LiquidityPosition storage position = _positions[positionId];
        if (position.provider != msg.sender) revert Errors.NotPositionHolder();
        
        uint256 currentValue = sharesToAmount(position.shares);
        uint256 depositValue = position.depositedAmount;
        
        if (currentValue > depositValue) {
            rewards = currentValue - depositValue;
            // Rewards are realized on withdrawal
        }
        
        return rewards;
    }
    
    // ============ Trading Against Pool ============
    
    function buyFromPool(
        uint256 optionId,
        uint256 quantity,
        uint256 maxPremium
    ) external override nonReentrant whenNotPaused returns (uint256 premium, uint256 fee) {
        if (!_poolConfig.isActive) revert Errors.PoolNotActive();
        
        (premium, fee) = quoteBuy(optionId, quantity);
        if (premium + fee > maxPremium) revert Errors.SlippageExceeded();
        
        // Check capacity
        int256 currentExposure = _optionExposure[optionId];
        if (uint256(_abs(currentExposure - int256(quantity))) > maxExposurePerOption) {
            revert Errors.ExposureLimitExceeded();
        }
        
        uint256 totalCost = premium + fee;
        IERC20(_poolConfig.settlementToken).safeTransferFrom(msg.sender, address(this), totalCost);
        
        // Update pool state
        _optionExposure[optionId] -= int256(quantity); // Pool is short
        _poolState.lockedLiquidity += premium;
        _poolState.availableLiquidity -= premium;
        _poolState.collectedFees += fee;
        totalFeesCollected += fee;
        
        _updateGreeks(optionId, -int256(quantity));
        _updateUtilization();
        
        emit OptionSold(optionId, msg.sender, quantity, premium, fee);
    }
    
    function sellToPool(
        uint256 optionId,
        uint256 quantity,
        uint256 minPremium
    ) external override nonReentrant whenNotPaused returns (uint256 premium) {
        if (!_poolConfig.isActive) revert Errors.PoolNotActive();
        
        premium = quoteSell(optionId, quantity);
        if (premium < minPremium) revert Errors.SlippageExceeded();
        
        if (premium > _poolState.availableLiquidity) revert Errors.InsufficientPoolLiquidity();
        
        // Update exposure
        _optionExposure[optionId] += int256(quantity); // Pool is long
        _poolState.availableLiquidity -= premium;
        
        _updateGreeks(optionId, int256(quantity));
        _updateUtilization();
        
        IERC20(_poolConfig.settlementToken).safeTransfer(msg.sender, premium);
        
        emit OptionBought(optionId, msg.sender, quantity, premium);
    }
    
    // ============ Quoting ============
    
    function quoteBuy(
        uint256 optionId,
        uint256 quantity
    ) public view override returns (uint256 premium, uint256 fee) {
        uint256 basePremium = optionsEngine.calculatePremium(optionId);
        
        // Apply spread (pool sells higher)
        uint256 spread = _calculateSpread(optionId, quantity, true);
        premium = (basePremium * (10000 + spread) / 10000) * quantity / 1e8;
        
        fee = (premium * _poolConfig.baseFee) / 10000;
        fee += _calculateDynamicFee(quantity);
    }
    
    function quoteSell(
        uint256 optionId,
        uint256 quantity
    ) public view override returns (uint256 premium) {
        uint256 basePremium = optionsEngine.calculatePremium(optionId);
        
        // Apply spread (pool buys lower)
        uint256 spread = _calculateSpread(optionId, quantity, false);
        premium = (basePremium * (10000 - spread) / 10000) * quantity / 1e8;
    }
    
    function _calculateSpread(
        uint256 optionId,
        uint256 quantity,
        bool isBuy
    ) internal view returns (uint256) {
        uint256 baseSpread = spreadMultiplier;
        
        // Increase spread based on utilization
        uint256 utilSpread = (_poolState.utilizationRate * utilizationMultiplier) / 10000;
        
        // Increase spread based on existing exposure
        int256 exposure = _optionExposure[optionId];
        uint256 exposureSpread = 0;
        
        if (isBuy && exposure < 0) {
            // Already short, increase spread for more shorts
            exposureSpread = uint256(-exposure) * 10;
        } else if (!isBuy && exposure > 0) {
            // Already long, increase spread
            exposureSpread = uint256(exposure) * 10;
        }
        
        return baseSpread + utilSpread + exposureSpread;
    }
    
    function _calculateDynamicFee(uint256 quantity) internal view returns (uint256) {
        return (quantity * _poolConfig.dynamicFeeMultiplier * _poolState.utilizationRate) / (10000 * 10000);
    }
    
    // ============ Pool State ============
    
    function getPoolState() external view override returns (PoolState memory) {
        return _poolState;
    }
    
    function getPoolConfig() external view override returns (PoolConfig memory) {
        return _poolConfig;
    }
    
    function getPoolExposure() external view override returns (PoolExposure memory) {
        return PoolExposure({
            netDelta: _netDelta,
            netGamma: _netGamma,
            netVega: _netVega,
            netTheta: _netTheta,
            maxLoss: _calculateMaxLoss()
        });
    }
    
    function getLiquidityPosition(uint256 positionId) external view override returns (LiquidityPosition memory) {
        return _positions[positionId];
    }
    
    function getProviderPositions(address provider) external view override returns (LiquidityPosition[] memory) {
        uint256[] storage positionIds = _providerPositions[provider];
        LiquidityPosition[] memory positions = new LiquidityPosition[](positionIds.length);
        for (uint256 i = 0; i < positionIds.length; i++) {
            positions[i] = _positions[positionIds[i]];
        }
        return positions;
    }
    
    // ============ Share Calculations ============
    
    function getSharePrice() public view override returns (uint256) {
        return _poolState.sharePrice;
    }
    
    function sharesToAmount(uint256 shares) public view override returns (uint256) {
        if (_poolState.totalShares == 0) return shares;
        return (shares * _poolState.totalLiquidity) / _poolState.totalShares;
    }
    
    function amountToShares(uint256 amount) public view override returns (uint256) {
        if (_poolState.totalShares == 0) return amount;
        return (amount * _poolState.totalShares) / _poolState.totalLiquidity;
    }
    
    function _updateSharePrice() internal {
        if (_poolState.totalShares == 0) {
            _poolState.sharePrice = 1e18;
        } else {
            _poolState.sharePrice = (_poolState.totalLiquidity * 1e18) / _poolState.totalShares;
        }
    }
    
    // ============ Risk Management ============
    
    function getUtilizationRate() external view override returns (uint256) {
        return _poolState.utilizationRate;
    }
    
    function getAvailableCapacity(uint256 optionId) external view override returns (uint256) {
        int256 exposure = _optionExposure[optionId];
        if (exposure >= int256(maxExposurePerOption)) return 0;
        return maxExposurePerOption - uint256(exposure);
    }
    
    function _updateUtilization() internal {
        if (_poolState.totalLiquidity == 0) {
            _poolState.utilizationRate = 0;
        } else {
            _poolState.utilizationRate = (_poolState.lockedLiquidity * 10000) / _poolState.totalLiquidity;
        }
    }
    
    function _updateGreeks(uint256 optionId, int256 quantityDelta) internal {
        (int256 delta, int256 gamma, int256 theta, int256 vega,) = optionsEngine.getOptionGreeks(optionId);
        
        _netDelta += (delta * quantityDelta) / 1e18;
        _netGamma += (gamma * quantityDelta) / 1e18;
        _netVega += (vega * quantityDelta) / 1e18;
        _netTheta += (theta * quantityDelta) / 1e18;
        
        emit GreeksUpdated(_netDelta, _netGamma, _netVega, _netTheta);
        emit ExposureUpdated(optionId, _optionExposure[optionId]);
    }
    
    function _calculateMaxLoss() internal view returns (uint256) {
        // Simplified max loss calculation
        return (_poolState.lockedLiquidity * 2);
    }
    
    function rebalance() external override onlyRole(HEDGER_ROLE) {
        // Implement rebalancing logic
        _updateSharePrice();
        emit PoolRebalanced(_poolConfig.underlyingAsset, 0, block.timestamp);
    }
    
    function hedgeDelta() external override onlyRole(HEDGER_ROLE) {
        // Delta hedging would interact with spot market
        // Implementation depends on available hedging venues
    }
    
    function _abs(int256 x) internal pure returns (uint256) {
        return x >= 0 ? uint256(x) : uint256(-x);
    }
    
    // ============ Admin Functions ============
    
    function setPoolConfig(
        uint256 minLiquidity,
        uint256 maxUtilization,
        uint256 baseFee,
        uint256 dynamicFeeMultiplier
    ) external onlyRole(ADMIN_ROLE) {
        _poolConfig.minLiquidity = minLiquidity;
        _poolConfig.maxUtilization = maxUtilization;
        _poolConfig.baseFee = baseFee;
        _poolConfig.dynamicFeeMultiplier = dynamicFeeMultiplier;
        emit PoolConfigUpdated(_poolConfig.underlyingAsset);
    }
    
    function setRiskParams(
        uint256 _maxExposurePerOption,
        uint256 _maxTotalExposure,
        uint256 _spreadMultiplier
    ) external onlyRole(ADMIN_ROLE) {
        maxExposurePerOption = _maxExposurePerOption;
        maxTotalExposure = _maxTotalExposure;
        spreadMultiplier = _spreadMultiplier;
    }
    
    function setActive(bool active) external onlyRole(ADMIN_ROLE) {
        _poolConfig.isActive = active;
    }
    
    function collectFees() external onlyRole(ADMIN_ROLE) {
        uint256 fees = _poolState.collectedFees;
        _poolState.collectedFees = 0;
        IERC20(_poolConfig.settlementToken).safeTransfer(msg.sender, fees);
        emit FeesCollected(fees, block.timestamp);
    }
    
    function pause() external onlyRole(ADMIN_ROLE) { _pause(); }
    function unpause() external onlyRole(ADMIN_ROLE) { _unpause(); }
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
