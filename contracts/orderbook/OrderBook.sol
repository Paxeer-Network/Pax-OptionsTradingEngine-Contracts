// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../interfaces/IOrderBook.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/ICollateralManager.sol";
import "../libraries/Errors.sol";

/**
 * @title OrderBook
 * @notice On-chain order book and matching engine for options trading
 */
contract OrderBook is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    IOrderBook 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant MATCHER_ROLE = keccak256("MATCHER_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    IOptionsEngine public optionsEngine;
    ICollateralManager public collateralManager;
    
    mapping(uint256 => Order) private _orders;
    uint256 private _orderIdCounter;
    uint256 private _tradeIdCounter;
    
    mapping(uint256 => mapping(uint256 => uint256[])) private _bids;
    mapping(uint256 => mapping(uint256 => uint256[])) private _asks;
    mapping(uint256 => uint256[]) private _bidPrices;
    mapping(uint256 => uint256[]) private _askPrices;
    
    mapping(address => uint256[]) private _traderOrders;
    mapping(uint256 => uint256[]) private _optionOrders;
    
    mapping(uint256 => Trade) private _trades;
    mapping(uint256 => uint256[]) private _optionTrades;
    mapping(address => uint256[]) private _traderTrades;
    
    mapping(uint256 => uint256) private _lastTradePrice;
    mapping(uint256 => uint256) private _24hVolume;
    mapping(uint256 => uint256) private _24hVolumeTimestamp;
    mapping(uint256 => uint256) private _totalOpenInterest;
    
    uint256 public minOrderSize;
    uint256 public maxOrderSize;
    uint256 public makerFee;
    uint256 public takerFee;
    address public feeRecipient;
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(address admin, address _optionsEngine, address _collateralManager) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(MATCHER_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        optionsEngine = IOptionsEngine(_optionsEngine);
        collateralManager = ICollateralManager(_collateralManager);
        feeRecipient = admin;
        minOrderSize = 1;
        maxOrderSize = 10000;
        makerFee = 10;
        takerFee = 20;
        _orderIdCounter = 1;
        _tradeIdCounter = 1;
    }
    
    function placeOrder(uint256 optionId, OrderType orderType, OrderSide side, uint256 price, uint256 quantity, TimeInForce timeInForce, uint256 expiration) external override nonReentrant whenNotPaused returns (uint256 orderId) {
        return _placeOrderInternal(msg.sender, optionId, orderType, side, price, quantity, timeInForce, expiration);
    }
    
    function _placeOrderInternal(address trader, uint256 optionId, OrderType orderType, OrderSide side, uint256 price, uint256 quantity, TimeInForce timeInForce, uint256 expiration) internal returns (uint256 orderId) {
        require(quantity >= minOrderSize && quantity <= maxOrderSize, "Invalid quantity");
        
        orderId = _orderIdCounter++;
        _orders[orderId] = Order({
            orderId: orderId, optionId: optionId, trader: trader, orderType: orderType,
            side: side, price: price, quantity: quantity, filledQuantity: 0, stopPrice: 0,
            timeInForce: timeInForce, expiration: expiration, status: OrderStatus.OPEN,
            createdAt: block.timestamp, updatedAt: block.timestamp
        });
        
        _traderOrders[trader].push(orderId);
        _optionOrders[optionId].push(orderId);
        
        if (orderType == OrderType.LIMIT) {
            _addToOrderBook(orderId);
            _tryMatch(optionId);
        } else if (orderType == OrderType.MARKET) {
            if (side == OrderSide.BUY) _matchAgainstAsks(orderId);
            else _matchAgainstBids(orderId);
        }
        
        emit OrderPlaced(orderId, optionId, trader, side, price, quantity);
    }
    
    function placeLimitOrder(uint256 optionId, OrderSide side, uint256 price, uint256 quantity) external override nonReentrant whenNotPaused returns (uint256) {
        return _placeOrderInternal(msg.sender, optionId, OrderType.LIMIT, side, price, quantity, TimeInForce.GTC, 0);
    }
    
    function placeMarketOrder(uint256 optionId, OrderSide side, uint256 quantity) external override nonReentrant whenNotPaused returns (uint256) {
        return _placeOrderInternal(msg.sender, optionId, OrderType.MARKET, side, 0, quantity, TimeInForce.IOC, 0);
    }
    
    function placeStopOrder(uint256 optionId, OrderSide side, uint256 stopPrice, uint256 quantity) external override returns (uint256 orderId) {
        orderId = _orderIdCounter++;
        _orders[orderId] = Order({
            orderId: orderId, optionId: optionId, trader: msg.sender, orderType: OrderType.STOP,
            side: side, price: 0, quantity: quantity, filledQuantity: 0, stopPrice: stopPrice,
            timeInForce: TimeInForce.GTC, expiration: 0, status: OrderStatus.OPEN,
            createdAt: block.timestamp, updatedAt: block.timestamp
        });
        _traderOrders[msg.sender].push(orderId);
        emit OrderPlaced(orderId, optionId, msg.sender, side, stopPrice, quantity);
    }
    
    function cancelOrder(uint256 orderId) external override {
        Order storage order = _orders[orderId];
        require(order.trader == msg.sender, "Not owner");
        require(order.status == OrderStatus.OPEN || order.status == OrderStatus.PARTIALLY_FILLED, "Cannot cancel");
        order.status = OrderStatus.CANCELLED;
        _removeFromOrderBook(orderId);
        emit OrderCancelled(orderId, msg.sender);
    }
    
    function cancelAllOrders(uint256 optionId) external override {
        uint256[] storage orderIds = _traderOrders[msg.sender];
        for (uint256 i = 0; i < orderIds.length; i++) {
            Order storage order = _orders[orderIds[i]];
            if (order.optionId == optionId && order.status == OrderStatus.OPEN) {
                order.status = OrderStatus.CANCELLED;
                _removeFromOrderBook(orderIds[i]);
            }
        }
    }
    
    function cancelAllOrdersForTrader(address trader) external override onlyRole(OPERATOR_ROLE) {
        uint256[] storage orderIds = _traderOrders[trader];
        for (uint256 i = 0; i < orderIds.length; i++) {
            if (_orders[orderIds[i]].status == OrderStatus.OPEN) {
                _orders[orderIds[i]].status = OrderStatus.CANCELLED;
                _removeFromOrderBook(orderIds[i]);
            }
        }
    }
    
    function modifyOrder(uint256 orderId, uint256 newPrice, uint256 newQuantity) external override {
        Order storage order = _orders[orderId];
        require(order.trader == msg.sender && order.status == OrderStatus.OPEN, "Cannot modify");
        _removeFromOrderBook(orderId);
        if (newPrice > 0) order.price = newPrice;
        if (newQuantity > 0) order.quantity = newQuantity;
        order.updatedAt = block.timestamp;
        _addToOrderBook(orderId);
        _tryMatch(order.optionId);
    }
    
    function _addToOrderBook(uint256 orderId) internal {
        Order storage order = _orders[orderId];
        if (order.side == OrderSide.BUY) {
            _bids[order.optionId][order.price].push(orderId);
            _insertPrice(_bidPrices[order.optionId], order.price, false);
        } else {
            _asks[order.optionId][order.price].push(orderId);
            _insertPrice(_askPrices[order.optionId], order.price, true);
        }
    }
    
    function _removeFromOrderBook(uint256 orderId) internal {
        Order storage order = _orders[orderId];
        if (order.side == OrderSide.BUY) {
            _removeOrder(_bids[order.optionId][order.price], orderId);
        } else {
            _removeOrder(_asks[order.optionId][order.price], orderId);
        }
    }
    
    function _insertPrice(uint256[] storage prices, uint256 price, bool asc) internal {
        for (uint256 i = 0; i < prices.length; i++) if (prices[i] == price) return;
        prices.push(price);
        for (uint256 i = prices.length - 1; i > 0; i--) {
            if ((asc && prices[i] < prices[i-1]) || (!asc && prices[i] > prices[i-1])) {
                (prices[i], prices[i-1]) = (prices[i-1], prices[i]);
            } else break;
        }
    }
    
    function _removeOrder(uint256[] storage orders, uint256 orderId) internal {
        for (uint256 i = 0; i < orders.length; i++) {
            if (orders[i] == orderId) { orders[i] = orders[orders.length - 1]; orders.pop(); break; }
        }
    }
    
    function _tryMatch(uint256 optionId) internal {
        while (_bidPrices[optionId].length > 0 && _askPrices[optionId].length > 0) {
            uint256 bestBid = _bidPrices[optionId][0];
            uint256 bestAsk = _askPrices[optionId][0];
            if (bestBid < bestAsk) break;
            
            uint256[] storage bidOrders = _bids[optionId][bestBid];
            uint256[] storage askOrders = _asks[optionId][bestAsk];
            if (bidOrders.length == 0 || askOrders.length == 0) break;
            
            _executeTrade(bidOrders[0], askOrders[0], bestAsk);
        }
    }
    
    function _matchAgainstAsks(uint256 buyOrderId) internal {
        Order storage buyOrder = _orders[buyOrderId];
        uint256[] storage askPrices = _askPrices[buyOrder.optionId];
        
        for (uint256 i = 0; i < askPrices.length && buyOrder.filledQuantity < buyOrder.quantity; i++) {
            uint256[] storage askOrders = _asks[buyOrder.optionId][askPrices[i]];
            for (uint256 j = 0; j < askOrders.length && buyOrder.filledQuantity < buyOrder.quantity; j++) {
                if (_orders[askOrders[j]].trader != buyOrder.trader) {
                    _executeTrade(buyOrderId, askOrders[j], askPrices[i]);
                }
            }
        }
    }
    
    function _matchAgainstBids(uint256 sellOrderId) internal {
        Order storage sellOrder = _orders[sellOrderId];
        uint256[] storage bidPrices = _bidPrices[sellOrder.optionId];
        
        for (uint256 i = 0; i < bidPrices.length && sellOrder.filledQuantity < sellOrder.quantity; i++) {
            uint256[] storage bidOrders = _bids[sellOrder.optionId][bidPrices[i]];
            for (uint256 j = 0; j < bidOrders.length && sellOrder.filledQuantity < sellOrder.quantity; j++) {
                if (_orders[bidOrders[j]].trader != sellOrder.trader) {
                    _executeTrade(bidOrders[j], sellOrderId, bidPrices[i]);
                }
            }
        }
    }
    
    function _executeTrade(uint256 buyOrderId, uint256 sellOrderId, uint256 price) internal {
        Order storage buyOrder = _orders[buyOrderId];
        Order storage sellOrder = _orders[sellOrderId];
        
        uint256 fillQty = _min(buyOrder.quantity - buyOrder.filledQuantity, sellOrder.quantity - sellOrder.filledQuantity);
        if (fillQty == 0) return;
        
        uint256 tradeId = _tradeIdCounter++;
        _trades[tradeId] = Trade({
            tradeId: tradeId, optionId: buyOrder.optionId, buyOrderId: buyOrderId, sellOrderId: sellOrderId,
            buyer: buyOrder.trader, seller: sellOrder.trader, price: price, quantity: fillQty,
            timestamp: block.timestamp, tradeHash: keccak256(abi.encodePacked(tradeId, block.timestamp))
        });
        
        buyOrder.filledQuantity += fillQty;
        sellOrder.filledQuantity += fillQty;
        
        if (buyOrder.filledQuantity >= buyOrder.quantity) { buyOrder.status = OrderStatus.FILLED; _removeFromOrderBook(buyOrderId); }
        else buyOrder.status = OrderStatus.PARTIALLY_FILLED;
        
        if (sellOrder.filledQuantity >= sellOrder.quantity) { sellOrder.status = OrderStatus.FILLED; _removeFromOrderBook(sellOrderId); }
        else sellOrder.status = OrderStatus.PARTIALLY_FILLED;
        
        _lastTradePrice[buyOrder.optionId] = price;
        _optionTrades[buyOrder.optionId].push(tradeId);
        
        emit TradeExecuted(tradeId, buyOrder.optionId, buyOrder.trader, sellOrder.trader, price, fillQty);
    }
    
    function _min(uint256 a, uint256 b) internal pure returns (uint256) { return a < b ? a : b; }
    
    function placeBatchOrders(uint256[] calldata optionIds, OrderType[] calldata orderTypes, OrderSide[] calldata sides, uint256[] calldata prices, uint256[] calldata quantities) external override returns (uint256[] memory orderIds) {
        orderIds = new uint256[](optionIds.length);
        for (uint256 i = 0; i < optionIds.length; i++) {
            orderIds[i] = this.placeOrder(optionIds[i], orderTypes[i], sides[i], prices[i], quantities[i], TimeInForce.GTC, 0);
        }
    }
    
    function cancelBatchOrders(uint256[] calldata orderIds) external override {
        for (uint256 i = 0; i < orderIds.length; i++) {
            if (_orders[orderIds[i]].trader == msg.sender) this.cancelOrder(orderIds[i]);
        }
    }
    
    function getOrder(uint256 orderId) external view override returns (Order memory) { return _orders[orderId]; }
    
    function getOpenOrders(address trader) external view override returns (Order[] memory) {
        uint256[] storage ids = _traderOrders[trader];
        uint256 count = 0;
        for (uint256 i = 0; i < ids.length; i++) if (_orders[ids[i]].status == OrderStatus.OPEN) count++;
        Order[] memory result = new Order[](count);
        uint256 idx = 0;
        for (uint256 i = 0; i < ids.length; i++) if (_orders[ids[i]].status == OrderStatus.OPEN) result[idx++] = _orders[ids[i]];
        return result;
    }
    
    function getOrdersByOption(uint256 optionId) external view override returns (Order[] memory) {
        uint256[] storage ids = _optionOrders[optionId];
        Order[] memory result = new Order[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) result[i] = _orders[ids[i]];
        return result;
    }
    
    function getTrade(uint256 tradeId) external view override returns (Trade memory) { return _trades[tradeId]; }
    
    function getTradeHistory(uint256 optionId, uint256 limit) external view override returns (Trade[] memory) {
        uint256[] storage ids = _optionTrades[optionId];
        uint256 count = limit < ids.length ? limit : ids.length;
        Trade[] memory result = new Trade[](count);
        for (uint256 i = 0; i < count; i++) result[i] = _trades[ids[ids.length - 1 - i]];
        return result;
    }
    
    function getBestBid(uint256 optionId) external view override returns (uint256 price, uint256 quantity) {
        if (_bidPrices[optionId].length == 0) return (0, 0);
        price = _bidPrices[optionId][0];
        uint256[] storage orders = _bids[optionId][price];
        for (uint256 i = 0; i < orders.length; i++) quantity += _orders[orders[i]].quantity - _orders[orders[i]].filledQuantity;
    }
    
    function getBestAsk(uint256 optionId) external view override returns (uint256 price, uint256 quantity) {
        if (_askPrices[optionId].length == 0) return (0, 0);
        price = _askPrices[optionId][0];
        uint256[] storage orders = _asks[optionId][price];
        for (uint256 i = 0; i < orders.length; i++) quantity += _orders[orders[i]].quantity - _orders[orders[i]].filledQuantity;
    }
    
    function getSpread(uint256 optionId) external view override returns (uint256) {
        (uint256 bid,) = this.getBestBid(optionId);
        (uint256 ask,) = this.getBestAsk(optionId);
        return (bid > 0 && ask > 0) ? ask - bid : 0;
    }
    
    function getMarketDepth(uint256 optionId, uint256 levels) external view override returns (MarketDepth memory depth) {
        depth.bids = new OrderBookLevel[](levels < _bidPrices[optionId].length ? levels : _bidPrices[optionId].length);
        depth.asks = new OrderBookLevel[](levels < _askPrices[optionId].length ? levels : _askPrices[optionId].length);
        depth.timestamp = block.timestamp;
        
        for (uint256 i = 0; i < depth.bids.length; i++) {
            uint256 price = _bidPrices[optionId][i];
            uint256 qty = 0;
            uint256[] storage orders = _bids[optionId][price];
            for (uint256 j = 0; j < orders.length; j++) qty += _orders[orders[j]].quantity - _orders[orders[j]].filledQuantity;
            depth.bids[i] = OrderBookLevel(price, qty, orders.length);
        }
        
        for (uint256 i = 0; i < depth.asks.length; i++) {
            uint256 price = _askPrices[optionId][i];
            uint256 qty = 0;
            uint256[] storage orders = _asks[optionId][price];
            for (uint256 j = 0; j < orders.length; j++) qty += _orders[orders[j]].quantity - _orders[orders[j]].filledQuantity;
            depth.asks[i] = OrderBookLevel(price, qty, orders.length);
        }
    }
    
    function getLastTradePrice(uint256 optionId) external view override returns (uint256) { return _lastTradePrice[optionId]; }
    function get24hVolume(uint256 optionId) external view override returns (uint256) { return _24hVolume[optionId]; }
    function getOpenInterest(uint256 optionId) external view override returns (uint256) { return _totalOpenInterest[optionId]; }
    
    function setFees(uint256 _makerFee, uint256 _takerFee) external onlyRole(ADMIN_ROLE) { makerFee = _makerFee; takerFee = _takerFee; }
    function setFeeRecipient(address _recipient) external onlyRole(ADMIN_ROLE) { feeRecipient = _recipient; }
    function pause() external onlyRole(ADMIN_ROLE) { _pause(); }
    function unpause() external onlyRole(ADMIN_ROLE) { _unpause(); }
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
