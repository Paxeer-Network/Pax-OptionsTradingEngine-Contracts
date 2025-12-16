// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ITokenRegistry
 * @notice Interface for managing supported tokenized assets (stocks, cryptos, indices)
 */
interface ITokenRegistry {
    
    enum AssetClass { CRYPTO, STOCK, INDEX, COMMODITY, FOREX, ETF }
    enum TradingStatus { ACTIVE, HALTED, DELISTED, PENDING }
    
    struct TokenInfo {
        bytes32 assetId;
        address tokenAddress;       // Address of the tokenized asset (if applicable)
        string symbol;              // Trading symbol
        string name;                // Full name
        AssetClass assetClass;
        uint8 decimals;
        TradingStatus status;
        uint256 minTradeSize;
        uint256 maxPositionSize;
        uint256 tickSize;           // Minimum price increment
        uint256 contractMultiplier; // For derivatives
        bytes32 oracleId;           // Oracle price feed ID
        bool isMarginable;
        uint256 marginRequirement;  // Basis points
        uint256 listingDate;
        string market;              // e.g., "NYSE", "NASDAQ", "CRYPTO"
    }
    
    struct TradingHours {
        uint8 openHour;
        uint8 openMinute;
        uint8 closeHour;
        uint8 closeMinute;
        int16 timezone;             // UTC offset in minutes
        bool[7] tradingDays;        // Sunday = 0
        bool is24h;
    }
    
    struct AssetMetadata {
        string sector;              // For stocks
        string industry;
        string country;
        string exchange;
        string isin;                // For stocks
        uint256 marketCap;
        uint256 circulatingSupply;  // For crypto
        uint256 totalSupply;
    }
    
    // Events
    event AssetListed(
        bytes32 indexed assetId,
        string symbol,
        AssetClass assetClass,
        address tokenAddress
    );
    
    event AssetDelisted(bytes32 indexed assetId, string reason);
    event AssetUpdated(bytes32 indexed assetId);
    event TradingStatusChanged(bytes32 indexed assetId, TradingStatus newStatus);
    event TradingHalted(bytes32 indexed assetId, string reason);
    event TradingResumed(bytes32 indexed assetId);
    
    // Asset management
    function listAsset(
        string calldata symbol,
        string calldata name,
        AssetClass assetClass,
        address tokenAddress,
        uint8 decimals,
        bytes32 oracleId
    ) external returns (bytes32 assetId);
    
    function delistAsset(bytes32 assetId, string calldata reason) external;
    function updateAsset(bytes32 assetId, TokenInfo calldata info) external;
    
    // Trading controls
    function haltTrading(bytes32 assetId, string calldata reason) external;
    function resumeTrading(bytes32 assetId) external;
    function setTradingStatus(bytes32 assetId, TradingStatus status) external;
    function setTradingHours(bytes32 assetId, TradingHours calldata tradingHours_) external;
    
    // Queries
    function getAsset(bytes32 assetId) external view returns (TokenInfo memory);
    function getAssetBySymbol(string calldata symbol) external view returns (TokenInfo memory);
    function getAssetByAddress(address tokenAddress) external view returns (TokenInfo memory);
    function getTradingHours(bytes32 assetId) external view returns (TradingHours memory);
    function getAssetMetadata(bytes32 assetId) external view returns (AssetMetadata memory);
    
    // Listings
    function getAllAssets() external view returns (bytes32[] memory);
    function getAssetsByClass(AssetClass assetClass) external view returns (bytes32[] memory);
    function getActiveAssets() external view returns (bytes32[] memory);
    function isAssetListed(bytes32 assetId) external view returns (bool);
    function isAssetTradable(bytes32 assetId) external view returns (bool);
    
    // Trading validation
    function validateTrade(
        bytes32 assetId,
        uint256 quantity,
        uint256 price
    ) external view returns (bool valid, string memory reason);
    
    function isWithinTradingHours(bytes32 assetId) external view returns (bool);
    function getTickSize(bytes32 assetId) external view returns (uint256);
    function roundToTick(bytes32 assetId, uint256 price) external view returns (uint256);
}
