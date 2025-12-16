// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/IOrderBook.sol";
import "../interfaces/ICollateralManager.sol";
import "../interfaces/IRiskManager.sol";

/**
 * @title OptionsController
 * @notice Main entry point for user interactions with the options trading system
 * @dev Coordinates between all system components
 */
contract OptionsController is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // System components
    address public optionsEngine;
    address public orderBook;
    address public collateralManager;
    address public riskManager;
    address public settlementEngine;
    address public liquidityPool;
    address public priceOracle;
    address public tokenRegistry;
    
    // User settings
    mapping(address => bool) public autoExerciseEnabled;
    mapping(address => uint256) public maxSlippageSetting; // Basis points
    
    // Trade statistics
    mapping(address => uint256) public totalTradesExecuted;
    mapping(address => uint256) public totalVolumeTraded;
    
    event TradeExecuted(
        address indexed trader,
        uint256 indexed optionId,
        bool isBuy,
        uint256 quantity,
        uint256 price
    );
    
    event PositionOpened(address indexed trader, uint256 indexed positionId, uint256 optionId);
    event PositionClosed(address indexed trader, uint256 indexed positionId, uint256 pnl);
    event CollateralDeposited(address indexed trader, address token, uint256 amount);
    event CollateralWithdrawn(address indexed trader, address token, uint256 amount);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(
        address admin,
        address _optionsEngine,
        address _orderBook,
        address _collateralManager,
        address _riskManager
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        optionsEngine = _optionsEngine;
        orderBook = _orderBook;
        collateralManager = _collateralManager;
        riskManager = _riskManager;
    }
    
    // ============ Trading Functions ============
    
    /**
     * @notice Buy options from the order book or liquidity pool
     * @param optionId The option to buy
     * @param quantity Number of contracts
     * @param maxPrice Maximum price willing to pay
     * @param usePool Whether to use liquidity pool instead of order book
     */
    function buyOption(
        uint256 optionId,
        uint256 quantity,
        uint256 maxPrice,
        bool usePool
    ) external nonReentrant whenNotPaused returns (uint256 positionId) {
        // Validate trade
        (bool allowed, string memory reason) = IRiskManager(riskManager).validateTrade(
            msg.sender,
            optionId,
            int256(quantity),
            maxPrice
        );
        require(allowed, reason);
        
        if (usePool && liquidityPool != address(0)) {
            // Buy from liquidity pool
            // Would integrate with LiquidityPool contract
        } else {
            // Place market order on order book
            uint256 orderId = IOrderBook(orderBook).placeMarketOrder(
                optionId,
                IOrderBook.OrderSide.BUY,
                quantity
            );
        }
        
        totalTradesExecuted[msg.sender]++;
        emit TradeExecuted(msg.sender, optionId, true, quantity, maxPrice);
    }
    
    /**
     * @notice Sell options on the order book or to liquidity pool
     */
    function sellOption(
        uint256 optionId,
        uint256 quantity,
        uint256 minPrice,
        bool usePool
    ) external nonReentrant whenNotPaused returns (uint256 orderId) {
        (bool allowed, string memory reason) = IRiskManager(riskManager).validateTrade(
            msg.sender,
            optionId,
            -int256(quantity),
            minPrice
        );
        require(allowed, reason);
        
        if (usePool && liquidityPool != address(0)) {
            // Sell to liquidity pool
        } else {
            orderId = IOrderBook(orderBook).placeMarketOrder(
                optionId,
                IOrderBook.OrderSide.SELL,
                quantity
            );
        }
        
        totalTradesExecuted[msg.sender]++;
        emit TradeExecuted(msg.sender, optionId, false, quantity, minPrice);
    }
    
    /**
     * @notice Place a limit order
     */
    function placeLimitOrder(
        uint256 optionId,
        bool isBuy,
        uint256 price,
        uint256 quantity
    ) external nonReentrant whenNotPaused returns (uint256 orderId) {
        (bool allowed, string memory reason) = IRiskManager(riskManager).validateTrade(
            msg.sender,
            optionId,
            isBuy ? int256(quantity) : -int256(quantity),
            price
        );
        require(allowed, reason);
        
        orderId = IOrderBook(orderBook).placeLimitOrder(
            optionId,
            isBuy ? IOrderBook.OrderSide.BUY : IOrderBook.OrderSide.SELL,
            price,
            quantity
        );
    }
    
    /**
     * @notice Write (sell) options by depositing collateral
     */
    function writeOption(
        uint256 optionId,
        uint256 quantity,
        uint256 collateralAmount
    ) external nonReentrant whenNotPaused returns (uint256 positionId) {
        positionId = IOptionsEngine(optionsEngine).writeOption(optionId, quantity, collateralAmount);
        emit PositionOpened(msg.sender, positionId, optionId);
    }
    
    /**
     * @notice Exercise an option position
     */
    function exerciseOption(uint256 positionId, uint256 quantity) external nonReentrant whenNotPaused returns (uint256 payoff) {
        payoff = IOptionsEngine(optionsEngine).exercise(positionId, quantity);
    }
    
    /**
     * @notice Close an existing position
     */
    function closePosition(
        uint256 positionId,
        uint256 quantity,
        uint256 minPrice
    ) external nonReentrant whenNotPaused returns (uint256 pnl) {
        pnl = IOptionsEngine(optionsEngine).closePosition(positionId, quantity, minPrice);
        emit PositionClosed(msg.sender, positionId, pnl);
    }
    
    // ============ Collateral Management ============
    
    function depositCollateral(address token, uint256 amount) external nonReentrant {
        ICollateralManager(collateralManager).depositFor(msg.sender, token, amount);
        emit CollateralDeposited(msg.sender, token, amount);
    }
    
    function withdrawCollateral(address token, uint256 amount) external nonReentrant {
        ICollateralManager(collateralManager).withdraw(token, amount);
        emit CollateralWithdrawn(msg.sender, token, amount);
    }
    
    // ============ Order Management ============
    
    function cancelOrder(uint256 orderId) external nonReentrant {
        IOrderBook(orderBook).cancelOrder(orderId);
    }
    
    function cancelAllOrders(uint256 optionId) external nonReentrant {
        IOrderBook(orderBook).cancelAllOrders(optionId);
    }
    
    // ============ View Functions ============
    
    function getAccountSummary(address account) external view returns (
        uint256 collateralValue,
        uint256 availableCollateral,
        uint256 lockedCollateral,
        uint256 marginLevel,
        uint256 openPositionCount
    ) {
        collateralValue = ICollateralManager(collateralManager).getTotalCollateralValue(account);
        availableCollateral = ICollateralManager(collateralManager).getAvailableCollateral(account);
        lockedCollateral = ICollateralManager(collateralManager).getLockedCollateral(account);
        marginLevel = ICollateralManager(collateralManager).getMarginLevel(account);
        
        IOptionsEngine.OptionPosition[] memory positions = IOptionsEngine(optionsEngine).getPositionsByHolder(account);
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].quantity != 0) openPositionCount++;
        }
    }
    
    function getPositions(address account) external view returns (IOptionsEngine.OptionPosition[] memory) {
        return IOptionsEngine(optionsEngine).getPositionsByHolder(account);
    }
    
    function getOpenOrders(address account) external view returns (IOrderBook.Order[] memory) {
        return IOrderBook(orderBook).getOpenOrders(account);
    }
    
    function getOptionChain(bytes32 assetId) external view returns (IOptionsEngine.Option[] memory) {
        return IOptionsEngine(optionsEngine).getOptionsByAsset(assetId);
    }
    
    function getMarketData(uint256 optionId) external view returns (
        uint256 premium,
        uint256 bestBid,
        uint256 bestBidQty,
        uint256 bestAsk,
        uint256 bestAskQty,
        uint256 lastPrice,
        uint256 volume24h
    ) {
        premium = IOptionsEngine(optionsEngine).calculatePremium(optionId);
        (bestBid, bestBidQty) = IOrderBook(orderBook).getBestBid(optionId);
        (bestAsk, bestAskQty) = IOrderBook(orderBook).getBestAsk(optionId);
        lastPrice = IOrderBook(orderBook).getLastTradePrice(optionId);
        volume24h = IOrderBook(orderBook).get24hVolume(optionId);
    }
    
    function getOptionGreeks(uint256 optionId) external view returns (
        int256 delta,
        int256 gamma,
        int256 theta,
        int256 vega,
        int256 rho
    ) {
        return IOptionsEngine(optionsEngine).getOptionGreeks(optionId);
    }
    
    // ============ User Settings ============
    
    function setAutoExercise(bool enabled) external {
        autoExerciseEnabled[msg.sender] = enabled;
    }
    
    function setMaxSlippage(uint256 slippageBps) external {
        require(slippageBps <= 1000, "Slippage too high"); // Max 10%
        maxSlippageSetting[msg.sender] = slippageBps;
    }
    
    // ============ Admin Functions ============
    
    function setComponents(
        address _optionsEngine,
        address _orderBook,
        address _collateralManager,
        address _riskManager,
        address _settlementEngine,
        address _liquidityPool,
        address _priceOracle,
        address _tokenRegistry
    ) external onlyRole(ADMIN_ROLE) {
        if (_optionsEngine != address(0)) optionsEngine = _optionsEngine;
        if (_orderBook != address(0)) orderBook = _orderBook;
        if (_collateralManager != address(0)) collateralManager = _collateralManager;
        if (_riskManager != address(0)) riskManager = _riskManager;
        if (_settlementEngine != address(0)) settlementEngine = _settlementEngine;
        if (_liquidityPool != address(0)) liquidityPool = _liquidityPool;
        if (_priceOracle != address(0)) priceOracle = _priceOracle;
        if (_tokenRegistry != address(0)) tokenRegistry = _tokenRegistry;
    }
    
    function pause() external onlyRole(ADMIN_ROLE) { _pause(); }
    function unpause() external onlyRole(ADMIN_ROLE) { _unpause(); }
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
