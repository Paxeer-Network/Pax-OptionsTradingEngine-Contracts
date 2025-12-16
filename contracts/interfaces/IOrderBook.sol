// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IOrderBook
 * @notice Interface for on-chain order book and matching engine
 */
interface IOrderBook {
    
    enum OrderType { MARKET, LIMIT, STOP, STOP_LIMIT }
    enum OrderSide { BUY, SELL }
    enum OrderStatus { OPEN, PARTIALLY_FILLED, FILLED, CANCELLED, EXPIRED }
    enum TimeInForce { GTC, IOC, FOK, GTD }  // Good Till Cancel, Immediate or Cancel, Fill or Kill, Good Till Date
    
    struct Order {
        uint256 orderId;
        uint256 optionId;
        address trader;
        OrderType orderType;
        OrderSide side;
        uint256 price;              // Limit price (0 for market orders)
        uint256 quantity;           // Original quantity
        uint256 filledQuantity;     // Amount filled
        uint256 stopPrice;          // For stop orders
        TimeInForce timeInForce;
        uint256 expiration;         // Order expiration (for GTD)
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
    
    struct OrderBookLevel {
        uint256 price;
        uint256 quantity;
        uint256 orderCount;
    }
    
    struct MarketDepth {
        OrderBookLevel[] bids;
        OrderBookLevel[] asks;
        uint256 timestamp;
    }
    
    // Events
    event OrderPlaced(
        uint256 indexed orderId,
        uint256 indexed optionId,
        address indexed trader,
        OrderSide side,
        uint256 price,
        uint256 quantity
    );
    
    event OrderCancelled(uint256 indexed orderId, address indexed trader);
    
    event OrderFilled(
        uint256 indexed orderId,
        uint256 filledQuantity,
        uint256 remainingQuantity
    );
    
    event TradeExecuted(
        uint256 indexed tradeId,
        uint256 indexed optionId,
        address indexed buyer,
        address seller,
        uint256 price,
        uint256 quantity
    );
    
    event OrderBookUpdated(uint256 indexed optionId, uint256 bestBid, uint256 bestAsk);
    
    // Order management
    function placeOrder(
        uint256 optionId,
        OrderType orderType,
        OrderSide side,
        uint256 price,
        uint256 quantity,
        TimeInForce timeInForce,
        uint256 expiration
    ) external returns (uint256 orderId);
    
    function placeLimitOrder(
        uint256 optionId,
        OrderSide side,
        uint256 price,
        uint256 quantity
    ) external returns (uint256 orderId);
    
    function placeMarketOrder(
        uint256 optionId,
        OrderSide side,
        uint256 quantity
    ) external returns (uint256 orderId);
    
    function placeStopOrder(
        uint256 optionId,
        OrderSide side,
        uint256 stopPrice,
        uint256 quantity
    ) external returns (uint256 orderId);
    
    function cancelOrder(uint256 orderId) external;
    function cancelAllOrders(uint256 optionId) external;
    function cancelAllOrdersForTrader(address trader) external;
    
    function modifyOrder(
        uint256 orderId,
        uint256 newPrice,
        uint256 newQuantity
    ) external;
    
    // Batch operations
    function placeBatchOrders(
        uint256[] calldata optionIds,
        OrderType[] calldata orderTypes,
        OrderSide[] calldata sides,
        uint256[] calldata prices,
        uint256[] calldata quantities
    ) external returns (uint256[] memory orderIds);
    
    function cancelBatchOrders(uint256[] calldata orderIds) external;
    
    // Queries
    function getOrder(uint256 orderId) external view returns (Order memory);
    function getOpenOrders(address trader) external view returns (Order[] memory);
    function getOrdersByOption(uint256 optionId) external view returns (Order[] memory);
    function getTrade(uint256 tradeId) external view returns (Trade memory);
    function getTradeHistory(uint256 optionId, uint256 limit) external view returns (Trade[] memory);
    
    // Market data
    function getBestBid(uint256 optionId) external view returns (uint256 price, uint256 quantity);
    function getBestAsk(uint256 optionId) external view returns (uint256 price, uint256 quantity);
    function getSpread(uint256 optionId) external view returns (uint256);
    function getMarketDepth(uint256 optionId, uint256 levels) external view returns (MarketDepth memory);
    function getLastTradePrice(uint256 optionId) external view returns (uint256);
    function get24hVolume(uint256 optionId) external view returns (uint256);
    function getOpenInterest(uint256 optionId) external view returns (uint256);
}
