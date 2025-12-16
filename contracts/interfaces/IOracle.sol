// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IOracle
 * @notice Interface for the price oracle system supporting tokenized stocks and cryptos
 */
interface IOracle {
    
    struct PriceData {
        uint256 price;              // Price in USD with 8 decimals
        uint256 timestamp;          // When the price was recorded
        uint256 confidence;         // Confidence interval (basis points)
        bool isValid;               // Whether the price is considered valid
    }
    
    struct AssetConfig {
        bytes32 assetId;            // Unique identifier for the asset
        string symbol;              // Trading symbol (e.g., "AAPL", "BTC")
        uint8 assetType;            // 0 = Crypto, 1 = Stock, 2 = Index, 3 = Commodity
        uint256 heartbeat;          // Max time between updates before stale
        uint256 deviationThreshold; // Max price deviation in basis points
        bool isActive;              // Whether asset is actively supported
    }
    
    event PriceUpdated(
        bytes32 indexed assetId,
        uint256 price,
        uint256 timestamp,
        address indexed updater
    );
    
    event AssetAdded(bytes32 indexed assetId, string symbol, uint8 assetType);
    event AssetRemoved(bytes32 indexed assetId);
    event AssetConfigUpdated(bytes32 indexed assetId);
    event OracleNodeAdded(address indexed node);
    event OracleNodeRemoved(address indexed node);
    
    // Price retrieval
    function getPrice(bytes32 assetId) external view returns (uint256 price, uint256 timestamp);
    function getPriceData(bytes32 assetId) external view returns (PriceData memory);
    function getLatestRoundData(bytes32 assetId) external view returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    );
    
    // Batch price retrieval
    function getPrices(bytes32[] calldata assetIds) external view returns (PriceData[] memory);
    
    // Price validity checks
    function isPriceValid(bytes32 assetId) external view returns (bool);
    function isPriceStale(bytes32 assetId) external view returns (bool);
    
    // Asset management
    function getAssetConfig(bytes32 assetId) external view returns (AssetConfig memory);
    function isAssetSupported(bytes32 assetId) external view returns (bool);
    function getSupportedAssets() external view returns (bytes32[] memory);
    
    // Historical data
    function getHistoricalPrice(bytes32 assetId, uint256 timestamp) external view returns (uint256);
    function getTWAP(bytes32 assetId, uint256 period) external view returns (uint256);
    
    // Volatility data
    function getImpliedVolatility(bytes32 assetId) external view returns (uint256);
    function getHistoricalVolatility(bytes32 assetId, uint256 period) external view returns (uint256);
}
