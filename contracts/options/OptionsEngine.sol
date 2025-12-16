// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/IOracle.sol";
import "../interfaces/ICollateralManager.sol";
import "../libraries/OptionsMath.sol";
import "../libraries/Errors.sol";

/**
 * @title OptionsEngine
 * @notice Core options engine for creating and managing option contracts
 */
contract OptionsEngine is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    IOptionsEngine 
{
    using OptionsMath for uint256;
    
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant SETTLER_ROLE = keccak256("SETTLER_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // External contracts
    IOracle public priceOracle;
    ICollateralManager public collateralManager;
    address public volatilityOracle;
    address public settlementEngine;
    address public orderBook;
    
    // Option storage
    mapping(uint256 => Option) private _options;
    mapping(uint256 => OptionPosition) private _positions;
    mapping(bytes32 => OptionSeries) private _series;
    
    // Counters
    uint256 private _optionIdCounter;
    uint256 private _positionIdCounter;
    
    // Indexes
    mapping(bytes32 => uint256[]) private _optionsByAsset;
    mapping(address => uint256[]) private _positionsByHolder;
    mapping(uint256 => uint256[]) private _positionsByOption;
    mapping(bytes32 => mapping(uint256 => uint256[])) private _optionsByExpiry; // assetId => expiry => optionIds
    
    // Open interest tracking
    mapping(uint256 => uint256) private _openInterest; // optionId => OI
    mapping(uint256 => uint256) private _totalLongPositions;
    mapping(uint256 => uint256) private _totalShortPositions;
    
    // Configuration
    uint256 public minExpiration;      // Minimum time to expiration
    uint256 public maxExpiration;      // Maximum time to expiration
    uint256 public defaultContractSize;
    uint256 public riskFreeRate;       // Annual risk-free rate (18 decimals)
    
    // Settlement tokens
    address public defaultSettlementToken;
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
    
    function initialize(
        address admin,
        address _priceOracle,
        address _collateralManager,
        address _settlementToken
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(SETTLER_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        priceOracle = IOracle(_priceOracle);
        collateralManager = ICollateralManager(_collateralManager);
        defaultSettlementToken = _settlementToken;
        
        minExpiration = 1 days;
        maxExpiration = 365 days;
        defaultContractSize = 100e8; // 100 units per contract
        riskFreeRate = 5e16;  // 5% annual rate
        
        _optionIdCounter = 1;
        _positionIdCounter = 1;
    }
    
    // ============ Option Creation ============
    
    function createOption(
        bytes32 underlyingAsset,
        OptionType optionType,
        OptionStyle style,
        uint256 strikePrice,
        uint256 expiration,
        uint256 contractSize,
        SettlementType settlement,
        address settlementToken
    ) external override onlyRole(OPERATOR_ROLE) whenNotPaused returns (uint256 optionId) {
        // Validations
        if (strikePrice == 0) revert Errors.InvalidStrikePrice();
        if (expiration <= block.timestamp) revert Errors.InvalidExpiration();
        if (expiration - block.timestamp < minExpiration) revert Errors.ExpirationTooSoon();
        if (expiration - block.timestamp > maxExpiration) revert Errors.ExpirationTooFar();
        
        // Verify asset is supported
        if (!priceOracle.isAssetSupported(underlyingAsset)) revert Errors.AssetNotSupported();
        
        optionId = _optionIdCounter++;
        
        // Generate series ID
        bytes32 seriesId = keccak256(abi.encodePacked(underlyingAsset, expiration));
        
        _options[optionId] = Option({
            optionId: optionId,
            underlyingAsset: underlyingAsset,
            optionType: optionType,
            style: style,
            strikePrice: strikePrice,
            expiration: expiration,
            contractSize: contractSize > 0 ? contractSize : defaultContractSize,
            premium: 0, // Will be calculated dynamically
            settlement: settlement,
            settlementToken: settlementToken != address(0) ? settlementToken : defaultSettlementToken,
            state: OptionState.ACTIVE,
            createdAt: block.timestamp,
            seriesId: seriesId
        });
        
        // Index
        _optionsByAsset[underlyingAsset].push(optionId);
        _optionsByExpiry[underlyingAsset][expiration].push(optionId);
        
        emit OptionCreated(optionId, underlyingAsset, optionType, strikePrice, expiration);
    }
    
    function createOptionSeries(
        bytes32 underlyingAsset,
        uint256 expiration,
        uint256[] calldata strikes
    ) external override onlyRole(OPERATOR_ROLE) returns (bytes32 seriesId) {
        seriesId = keccak256(abi.encodePacked(underlyingAsset, expiration));
        
        _series[seriesId] = OptionSeries({
            seriesId: seriesId,
            underlyingAsset: underlyingAsset,
            expiration: expiration,
            strikes: strikes,
            isActive: true
        });
        
        // Create options for each strike (both calls and puts)
        for (uint256 i = 0; i < strikes.length; i++) {
            // Create call
            _createOptionInternal(
                underlyingAsset,
                OptionType.CALL,
                OptionStyle.EUROPEAN,
                strikes[i],
                expiration,
                seriesId
            );
            
            // Create put
            _createOptionInternal(
                underlyingAsset,
                OptionType.PUT,
                OptionStyle.EUROPEAN,
                strikes[i],
                expiration,
                seriesId
            );
        }
        
        emit OptionSeriesCreated(seriesId, underlyingAsset);
    }
    
    function _createOptionInternal(
        bytes32 underlyingAsset,
        OptionType optionType,
        OptionStyle style,
        uint256 strikePrice,
        uint256 expiration,
        bytes32 seriesId
    ) internal returns (uint256 optionId) {
        optionId = _optionIdCounter++;
        
        _options[optionId] = Option({
            optionId: optionId,
            underlyingAsset: underlyingAsset,
            optionType: optionType,
            style: style,
            strikePrice: strikePrice,
            expiration: expiration,
            contractSize: defaultContractSize,
            premium: 0,
            settlement: SettlementType.CASH,
            settlementToken: defaultSettlementToken,
            state: OptionState.ACTIVE,
            createdAt: block.timestamp,
            seriesId: seriesId
        });
        
        _optionsByAsset[underlyingAsset].push(optionId);
        _optionsByExpiry[underlyingAsset][expiration].push(optionId);
    }
    
    // ============ Position Management ============
    
    function openPosition(
        uint256 optionId,
        int256 quantity,
        uint256 maxPremium
    ) external override nonReentrant whenNotPaused returns (uint256 positionId) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) revert Errors.OptionNotFound();
        if (option.state != OptionState.ACTIVE) revert Errors.OptionNotExercisable();
        if (block.timestamp >= option.expiration) revert Errors.OptionExpired();
        
        // Calculate premium
        uint256 premium = calculatePremium(optionId);
        uint256 totalPremium = (premium * _abs(quantity)) / 1e8;
        
        if (quantity > 0 && totalPremium > maxPremium) revert Errors.SlippageExceeded();
        
        positionId = _positionIdCounter++;
        
        _positions[positionId] = OptionPosition({
            positionId: positionId,
            optionId: optionId,
            holder: msg.sender,
            quantity: quantity,
            collateralAmount: 0,
            averagePrice: premium,
            openedAt: block.timestamp,
            lastUpdatedAt: block.timestamp
        });
        
        // Handle collateral
        if (quantity > 0) {
            // Long position - pay premium
            collateralManager.lockCollateral(msg.sender, positionId, totalPremium);
        } else {
            // Short position - lock collateral for margin
            uint256 marginRequired = _calculateWriterMargin(optionId, uint256(-quantity));
            collateralManager.lockCollateral(msg.sender, positionId, marginRequired);
            _positions[positionId].collateralAmount = marginRequired;
        }
        
        // Update tracking
        _positionsByHolder[msg.sender].push(positionId);
        _positionsByOption[optionId].push(positionId);
        
        if (quantity > 0) {
            _totalLongPositions[optionId] += uint256(quantity);
        } else {
            _totalShortPositions[optionId] += uint256(-quantity);
        }
        _updateOpenInterest(optionId);
        
        emit PositionOpened(positionId, optionId, msg.sender, quantity, totalPremium);
    }
    
    function closePosition(
        uint256 positionId,
        uint256 quantity,
        uint256 minPremium
    ) external override nonReentrant whenNotPaused returns (uint256 pnl) {
        OptionPosition storage position = _positions[positionId];
        if (position.positionId == 0) revert Errors.PositionNotFound();
        if (position.holder != msg.sender) revert Errors.NotPositionHolder();
        
        uint256 absQuantity = _abs(position.quantity);
        if (quantity > absQuantity) revert Errors.InsufficientPosition();
        
        Option storage option = _options[position.optionId];
        uint256 currentPremium = calculatePremium(position.optionId);
        
        // Calculate PnL
        if (position.quantity > 0) {
            // Closing long position
            pnl = currentPremium > position.averagePrice 
                ? (currentPremium - position.averagePrice) * quantity / 1e8
                : 0;
            
            if (currentPremium < minPremium) revert Errors.SlippageExceeded();
            
            _totalLongPositions[position.optionId] -= quantity;
        } else {
            // Closing short position
            pnl = position.averagePrice > currentPremium
                ? (position.averagePrice - currentPremium) * quantity / 1e8
                : 0;
            
            _totalShortPositions[position.optionId] -= quantity;
        }
        
        // Release collateral proportionally
        uint256 collateralToRelease = (position.collateralAmount * quantity) / absQuantity;
        if (collateralToRelease > 0) {
            collateralManager.releaseCollateral(msg.sender, positionId, collateralToRelease);
            position.collateralAmount -= collateralToRelease;
        }
        
        // Update position
        if (position.quantity > 0) {
            position.quantity -= int256(quantity);
        } else {
            position.quantity += int256(quantity);
        }
        position.lastUpdatedAt = block.timestamp;
        
        _updateOpenInterest(position.optionId);
        
        emit PositionClosed(positionId, msg.sender, int256(quantity), pnl);
    }
    
    function writeOption(
        uint256 optionId,
        uint256 quantity,
        uint256 collateralAmount
    ) external override nonReentrant whenNotPaused returns (uint256 positionId) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) revert Errors.OptionNotFound();
        if (option.state != OptionState.ACTIVE) revert Errors.OptionNotExercisable();
        if (block.timestamp >= option.expiration) revert Errors.OptionExpired();
        
        // Calculate required margin
        uint256 requiredMargin = _calculateWriterMargin(optionId, quantity);
        if (collateralAmount < requiredMargin) revert Errors.InsufficientCollateral();
        
        positionId = _positionIdCounter++;
        
        _positions[positionId] = OptionPosition({
            positionId: positionId,
            optionId: optionId,
            holder: msg.sender,
            quantity: -int256(quantity), // Negative for short
            collateralAmount: collateralAmount,
            averagePrice: calculatePremium(optionId),
            openedAt: block.timestamp,
            lastUpdatedAt: block.timestamp
        });
        
        // Lock collateral
        collateralManager.lockCollateral(msg.sender, positionId, collateralAmount);
        
        // Update tracking
        _positionsByHolder[msg.sender].push(positionId);
        _positionsByOption[optionId].push(positionId);
        _totalShortPositions[optionId] += quantity;
        _updateOpenInterest(optionId);
        
        uint256 premium = (calculatePremium(optionId) * quantity) / 1e8;
        emit PositionOpened(positionId, optionId, msg.sender, -int256(quantity), premium);
    }
    
    function _calculateWriterMargin(uint256 optionId, uint256 quantity) internal view returns (uint256) {
        Option storage option = _options[optionId];
        (uint256 spotPrice,) = priceOracle.getPrice(option.underlyingAsset);
        
        // Margin = max(20% of underlying, 10% of strike) * quantity * contract size
        uint256 marginPercent = 2000; // 20%
        uint256 underlyingMargin = (spotPrice * marginPercent * quantity * option.contractSize) / (10000 * 1e8);
        uint256 strikeMargin = (option.strikePrice * 1000 * quantity * option.contractSize) / (10000 * 1e8);
        
        return underlyingMargin > strikeMargin ? underlyingMargin : strikeMargin;
    }
    
    function _updateOpenInterest(uint256 optionId) internal {
        _openInterest[optionId] = _totalLongPositions[optionId] < _totalShortPositions[optionId]
            ? _totalLongPositions[optionId]
            : _totalShortPositions[optionId];
    }
    
    // ============ Exercise & Settlement ============
    
    function exercise(
        uint256 positionId,
        uint256 quantity
    ) external override nonReentrant whenNotPaused returns (uint256 payoff) {
        OptionPosition storage position = _positions[positionId];
        if (position.positionId == 0) revert Errors.PositionNotFound();
        if (position.holder != msg.sender) revert Errors.NotPositionHolder();
        if (position.quantity <= 0) revert Errors.LongPositionRequired();
        
        Option storage option = _options[position.optionId];
        
        // Check if exercisable
        if (option.style == OptionStyle.EUROPEAN && block.timestamp < option.expiration) {
            revert Errors.OptionNotExercisable();
        }
        if (block.timestamp > option.expiration) revert Errors.OptionExpired();
        
        uint256 positionQuantity = uint256(position.quantity);
        if (quantity > positionQuantity) quantity = positionQuantity;
        
        // Calculate payoff
        payoff = calculateIntrinsicValue(position.optionId) * quantity * option.contractSize / 1e16;
        
        if (payoff == 0) revert Errors.OptionNotExercisable();
        
        // Update position
        position.quantity -= int256(quantity);
        position.lastUpdatedAt = block.timestamp;
        
        if (position.quantity == 0) {
            option.state = OptionState.EXERCISED;
        }
        
        // Release collateral and transfer payoff
        uint256 collateralToRelease = (position.collateralAmount * quantity) / positionQuantity;
        collateralManager.releaseCollateral(msg.sender, positionId, collateralToRelease);
        
        _totalLongPositions[position.optionId] -= quantity;
        _updateOpenInterest(position.optionId);
        
        emit OptionExercised(position.optionId, positionId, msg.sender, quantity, payoff);
    }
    
    function settleExpired(uint256 optionId) external override onlyRole(SETTLER_ROLE) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) revert Errors.OptionNotFound();
        if (block.timestamp < option.expiration) revert Errors.OptionNotExpired();
        if (option.state != OptionState.ACTIVE) revert Errors.OptionAlreadyExercised();
        
        (uint256 settlementPrice,) = priceOracle.getPrice(option.underlyingAsset);
        
        option.state = OptionState.EXPIRED;
        
        emit OptionExpired(optionId, settlementPrice);
    }
    
    function batchSettle(uint256[] calldata optionIds) external override onlyRole(SETTLER_ROLE) {
        for (uint256 i = 0; i < optionIds.length; i++) {
            try this.settleExpired(optionIds[i]) {} catch {}
        }
    }
    
    // ============ Pricing ============
    
    function calculatePremium(uint256 optionId) public view override returns (uint256) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) return 0;
        
        (uint256 spotPrice,) = priceOracle.getPrice(option.underlyingAsset);
        uint256 timeToExpiry = OptionsMath.timeToExpiry(option.expiration);
        
        // Get volatility (default to 50% if not available)
        uint256 volatility = 5e17; // 50%
        try IOracle(volatilityOracle).getImpliedVolatility(option.underlyingAsset) returns (uint256 iv) {
            if (iv > 0) volatility = iv;
        } catch {}
        
        if (option.optionType == OptionType.CALL) {
            return OptionsMath.blackScholesCall(
                spotPrice,
                option.strikePrice,
                timeToExpiry,
                riskFreeRate,
                volatility
            );
        } else {
            return OptionsMath.blackScholesPut(
                spotPrice,
                option.strikePrice,
                timeToExpiry,
                riskFreeRate,
                volatility
            );
        }
    }
    
    function calculateIntrinsicValue(uint256 optionId) public view override returns (uint256) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) return 0;
        
        (uint256 spotPrice,) = priceOracle.getPrice(option.underlyingAsset);
        
        return OptionsMath.intrinsicValue(
            spotPrice,
            option.strikePrice,
            option.optionType == OptionType.CALL
        );
    }
    
    function calculateTimeValue(uint256 optionId) external view override returns (uint256) {
        uint256 premium = calculatePremium(optionId);
        uint256 intrinsic = calculateIntrinsicValue(optionId);
        return premium > intrinsic ? premium - intrinsic : 0;
    }
    
    function getOptionGreeks(uint256 optionId) external view override returns (
        int256 delta,
        int256 gamma,
        int256 theta,
        int256 vega,
        int256 rho
    ) {
        Option storage option = _options[optionId];
        if (option.optionId == 0) return (0, 0, 0, 0, 0);
        
        (uint256 spotPrice,) = priceOracle.getPrice(option.underlyingAsset);
        uint256 timeToExpiry = OptionsMath.timeToExpiry(option.expiration);
        uint256 volatility = 5e17;
        
        bool isCall = option.optionType == OptionType.CALL;
        
        delta = OptionsMath.calculateDelta(spotPrice, option.strikePrice, timeToExpiry, riskFreeRate, volatility, isCall);
        gamma = OptionsMath.calculateGamma(spotPrice, option.strikePrice, timeToExpiry, riskFreeRate, volatility);
        theta = OptionsMath.calculateTheta(spotPrice, option.strikePrice, timeToExpiry, riskFreeRate, volatility, isCall);
        vega = OptionsMath.calculateVega(spotPrice, option.strikePrice, timeToExpiry, riskFreeRate, volatility);
        rho = OptionsMath.calculateRho(spotPrice, option.strikePrice, timeToExpiry, riskFreeRate, volatility, isCall);
    }
    
    // ============ Queries ============
    
    function getOption(uint256 optionId) external view override returns (Option memory) {
        return _options[optionId];
    }
    
    function getPosition(uint256 positionId) external view override returns (OptionPosition memory) {
        return _positions[positionId];
    }
    
    function getPositionsByHolder(address holder) external view override returns (OptionPosition[] memory) {
        uint256[] storage positionIds = _positionsByHolder[holder];
        OptionPosition[] memory positions = new OptionPosition[](positionIds.length);
        
        for (uint256 i = 0; i < positionIds.length; i++) {
            positions[i] = _positions[positionIds[i]];
        }
        
        return positions;
    }
    
    function getOptionsByAsset(bytes32 assetId) external view override returns (Option[] memory) {
        uint256[] storage optionIds = _optionsByAsset[assetId];
        Option[] memory options = new Option[](optionIds.length);
        
        for (uint256 i = 0; i < optionIds.length; i++) {
            options[i] = _options[optionIds[i]];
        }
        
        return options;
    }
    
    function getOptionSeries(bytes32 seriesId) external view override returns (OptionSeries memory) {
        return _series[seriesId];
    }
    
    function getOpenInterest(uint256 optionId) external view returns (uint256) {
        return _openInterest[optionId];
    }
    
    // ============ Admin Functions ============
    
    function setVolatilityOracle(address _oracle) external onlyRole(ADMIN_ROLE) {
        volatilityOracle = _oracle;
    }
    
    function setSettlementEngine(address _engine) external onlyRole(ADMIN_ROLE) {
        settlementEngine = _engine;
    }
    
    function setOrderBook(address _orderBook) external onlyRole(ADMIN_ROLE) {
        orderBook = _orderBook;
    }
    
    function setExpirationLimits(uint256 _min, uint256 _max) external onlyRole(ADMIN_ROLE) {
        minExpiration = _min;
        maxExpiration = _max;
    }
    
    function setDefaultContractSize(uint256 _size) external onlyRole(ADMIN_ROLE) {
        defaultContractSize = _size;
    }
    
    function setRiskFreeRate(uint256 _rate) external onlyRole(ADMIN_ROLE) {
        riskFreeRate = _rate;
    }
    
    function _abs(int256 x) internal pure returns (uint256) {
        return x >= 0 ? uint256(x) : uint256(-x);
    }
    
    // ============ Emergency ============
    
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }
    
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
    
    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADER_ROLE) {}
}
