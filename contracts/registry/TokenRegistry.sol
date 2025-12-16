// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../interfaces/ITokenRegistry.sol";
import "../libraries/Errors.sol";

/**
 * @title TokenRegistry
 * @notice Registry for managing supported tokenized assets (stocks, cryptos, indices)
 */
contract TokenRegistry is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    UUPSUpgradeable,
    ITokenRegistry 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // Asset storage
    mapping(bytes32 => TokenInfo) private _assets;
    mapping(string => bytes32) private _symbolToAssetId;
    mapping(address => bytes32) private _addressToAssetId;
    mapping(bytes32 => TradingHours) private _tradingHours;
    mapping(bytes32 => AssetMetadata) private _metadata;
    
    // Asset listings
    bytes32[] private _allAssets;
    mapping(AssetClass => bytes32[]) private _assetsByClass;
    mapping(bytes32 => uint256) private _assetIndex;
    
    // Trading halts
    mapping(bytes32 => string) private _haltReasons;
    
    // Configuration
    uint256 public defaultMinTradeSize;
    uint256 public defaultMaxPositionSize;
    
    event HaltReasonSet(bytes32 indexed assetId, string reason);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
    
    function initialize(address admin) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        defaultMinTradeSize = 1e8;  // 1 unit
        defaultMaxPositionSize = 1000000e8; // 1M units
    }
    
    // ============ Asset Listing ============
    
    function listAsset(
        string calldata symbol,
        string calldata name,
        AssetClass assetClass,
        address tokenAddress,
        uint8 decimals,
        bytes32 oracleId
    ) external onlyRole(ADMIN_ROLE) returns (bytes32 assetId) {
        // Generate asset ID from symbol
        assetId = keccak256(abi.encodePacked(symbol, block.timestamp));
        
        if (_assets[assetId].listingDate > 0) revert Errors.AssetAlreadyListed();
        if (_symbolToAssetId[symbol] != bytes32(0)) revert Errors.AssetAlreadyListed();
        
        _assets[assetId] = TokenInfo({
            assetId: assetId,
            tokenAddress: tokenAddress,
            symbol: symbol,
            name: name,
            assetClass: assetClass,
            decimals: decimals,
            status: TradingStatus.ACTIVE,
            minTradeSize: defaultMinTradeSize,
            maxPositionSize: defaultMaxPositionSize,
            tickSize: 1, // 1 cent for 8 decimal prices
            contractMultiplier: 100, // Standard option contract = 100 shares
            oracleId: oracleId,
            isMarginable: true,
            marginRequirement: 2000, // 20% margin
            listingDate: block.timestamp,
            market: _getDefaultMarket(assetClass)
        });
        
        _symbolToAssetId[symbol] = assetId;
        if (tokenAddress != address(0)) {
            _addressToAssetId[tokenAddress] = assetId;
        }
        
        _assetIndex[assetId] = _allAssets.length;
        _allAssets.push(assetId);
        _assetsByClass[assetClass].push(assetId);
        
        // Set default trading hours based on asset class
        _setDefaultTradingHours(assetId, assetClass);
        
        emit AssetListed(assetId, symbol, assetClass, tokenAddress);
    }
    
    function delistAsset(bytes32 assetId, string calldata reason) external onlyRole(ADMIN_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        
        _assets[assetId].status = TradingStatus.DELISTED;
        _haltReasons[assetId] = reason;
        
        emit AssetDelisted(assetId, reason);
    }
    
    function updateAsset(bytes32 assetId, TokenInfo calldata info) external onlyRole(ADMIN_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        
        // Preserve immutable fields
        TokenInfo storage existing = _assets[assetId];
        existing.minTradeSize = info.minTradeSize;
        existing.maxPositionSize = info.maxPositionSize;
        existing.tickSize = info.tickSize;
        existing.contractMultiplier = info.contractMultiplier;
        existing.isMarginable = info.isMarginable;
        existing.marginRequirement = info.marginRequirement;
        existing.market = info.market;
        
        emit AssetUpdated(assetId);
    }
    
    // ============ Trading Controls ============
    
    function haltTrading(bytes32 assetId, string calldata reason) external onlyRole(OPERATOR_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        
        _assets[assetId].status = TradingStatus.HALTED;
        _haltReasons[assetId] = reason;
        
        emit TradingHalted(assetId, reason);
        emit HaltReasonSet(assetId, reason);
    }
    
    function resumeTrading(bytes32 assetId) external onlyRole(OPERATOR_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        if (_assets[assetId].status == TradingStatus.DELISTED) revert Errors.AssetDelisted();
        
        _assets[assetId].status = TradingStatus.ACTIVE;
        delete _haltReasons[assetId];
        
        emit TradingResumed(assetId);
    }
    
    function setTradingStatus(bytes32 assetId, TradingStatus status) external onlyRole(OPERATOR_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        
        _assets[assetId].status = status;
        emit TradingStatusChanged(assetId, status);
    }
    
    function setTradingHours(bytes32 assetId, TradingHours calldata tradingHours_) external onlyRole(ADMIN_ROLE) {
        if (_assets[assetId].listingDate == 0) revert Errors.AssetNotListed();
        
        _tradingHours[assetId] = tradingHours_;
    }
    
    // ============ Queries ============
    
    function getAsset(bytes32 assetId) external view override returns (TokenInfo memory) {
        return _assets[assetId];
    }
    
    function getAssetBySymbol(string calldata symbol) external view override returns (TokenInfo memory) {
        bytes32 assetId = _symbolToAssetId[symbol];
        return _assets[assetId];
    }
    
    function getAssetByAddress(address tokenAddress) external view override returns (TokenInfo memory) {
        bytes32 assetId = _addressToAssetId[tokenAddress];
        return _assets[assetId];
    }
    
    function getTradingHours(bytes32 assetId) external view override returns (TradingHours memory) {
        return _tradingHours[assetId];
    }
    
    function getAssetMetadata(bytes32 assetId) external view override returns (AssetMetadata memory) {
        return _metadata[assetId];
    }
    
    function getAllAssets() external view override returns (bytes32[] memory) {
        return _allAssets;
    }
    
    function getAssetsByClass(AssetClass assetClass) external view override returns (bytes32[] memory) {
        return _assetsByClass[assetClass];
    }
    
    function getActiveAssets() external view override returns (bytes32[] memory) {
        uint256 count = 0;
        for (uint256 i = 0; i < _allAssets.length; i++) {
            if (_assets[_allAssets[i]].status == TradingStatus.ACTIVE) {
                count++;
            }
        }
        
        bytes32[] memory activeAssets = new bytes32[](count);
        uint256 index = 0;
        for (uint256 i = 0; i < _allAssets.length; i++) {
            if (_assets[_allAssets[i]].status == TradingStatus.ACTIVE) {
                activeAssets[index] = _allAssets[i];
                index++;
            }
        }
        
        return activeAssets;
    }
    
    function isAssetListed(bytes32 assetId) external view override returns (bool) {
        return _assets[assetId].listingDate > 0;
    }
    
    function isAssetTradable(bytes32 assetId) external view override returns (bool) {
        TokenInfo storage asset = _assets[assetId];
        return asset.listingDate > 0 && asset.status == TradingStatus.ACTIVE;
    }
    
    // ============ Trade Validation ============
    
    function validateTrade(
        bytes32 assetId,
        uint256 quantity,
        uint256 price
    ) external view override returns (bool valid, string memory reason) {
        TokenInfo storage asset = _assets[assetId];
        
        if (asset.listingDate == 0) {
            return (false, "Asset not listed");
        }
        
        if (asset.status != TradingStatus.ACTIVE) {
            return (false, "Trading not active");
        }
        
        if (quantity < asset.minTradeSize) {
            return (false, "Below minimum trade size");
        }
        
        if (quantity > asset.maxPositionSize) {
            return (false, "Exceeds maximum position size");
        }
        
        if (price % asset.tickSize != 0) {
            return (false, "Price not on tick");
        }
        
        return (true, "");
    }
    
    function isWithinTradingHours(bytes32 assetId) external view override returns (bool) {
        TradingHours storage th = _tradingHours[assetId];
        
        // 24h trading
        if (th.is24h) return true;
        
        // Get current time adjusted for timezone
        uint256 currentTime = block.timestamp;
        int256 timezoneOffset = int256(th.timezone) * 60;
        int256 adjustedTime = int256(currentTime) + timezoneOffset;
        
        // Get day of week (0 = Sunday)
        uint256 dayOfWeek = (uint256(adjustedTime) / 1 days + 4) % 7;
        
        // Check if trading day
        if (!th.tradingDays[dayOfWeek]) return false;
        
        // Get time of day in minutes
        uint256 minuteOfDay = (uint256(adjustedTime) % 1 days) / 60;
        uint256 openMinute = uint256(th.openHour) * 60 + uint256(th.openMinute);
        uint256 closeMinute = uint256(th.closeHour) * 60 + uint256(th.closeMinute);
        
        return minuteOfDay >= openMinute && minuteOfDay < closeMinute;
    }
    
    function getTickSize(bytes32 assetId) external view override returns (uint256) {
        return _assets[assetId].tickSize;
    }
    
    function roundToTick(bytes32 assetId, uint256 price) external view override returns (uint256) {
        uint256 tickSize = _assets[assetId].tickSize;
        if (tickSize == 0) return price;
        return (price / tickSize) * tickSize;
    }
    
    // ============ Metadata ============
    
    function setAssetMetadata(
        bytes32 assetId,
        string calldata sector,
        string calldata industry,
        string calldata country,
        string calldata exchange,
        string calldata isin
    ) external onlyRole(ADMIN_ROLE) {
        _metadata[assetId] = AssetMetadata({
            sector: sector,
            industry: industry,
            country: country,
            exchange: exchange,
            isin: isin,
            marketCap: 0,
            circulatingSupply: 0,
            totalSupply: 0
        });
    }
    
    function updateMarketData(
        bytes32 assetId,
        uint256 marketCap,
        uint256 circulatingSupply,
        uint256 totalSupply
    ) external onlyRole(OPERATOR_ROLE) {
        _metadata[assetId].marketCap = marketCap;
        _metadata[assetId].circulatingSupply = circulatingSupply;
        _metadata[assetId].totalSupply = totalSupply;
    }
    
    // ============ Internal Helpers ============
    
    function _getDefaultMarket(AssetClass assetClass) internal pure returns (string memory) {
        if (assetClass == AssetClass.CRYPTO) return "CRYPTO";
        if (assetClass == AssetClass.STOCK) return "NYSE";
        if (assetClass == AssetClass.INDEX) return "INDEX";
        if (assetClass == AssetClass.COMMODITY) return "COMMODITY";
        if (assetClass == AssetClass.FOREX) return "FOREX";
        if (assetClass == AssetClass.ETF) return "ETF";
        return "OTHER";
    }
    
    function _setDefaultTradingHours(bytes32 assetId, AssetClass assetClass) internal {
        if (assetClass == AssetClass.CRYPTO) {
            // 24/7 trading for crypto
            _tradingHours[assetId] = TradingHours({
                openHour: 0,
                openMinute: 0,
                closeHour: 23,
                closeMinute: 59,
                timezone: 0, // UTC
                tradingDays: [true, true, true, true, true, true, true],
                is24h: true
            });
        } else {
            // Standard market hours (9:30 AM - 4:00 PM EST)
            _tradingHours[assetId] = TradingHours({
                openHour: 9,
                openMinute: 30,
                closeHour: 16,
                closeMinute: 0,
                timezone: -300, // EST (UTC-5)
                tradingDays: [false, true, true, true, true, true, false], // Mon-Fri
                is24h: false
            });
        }
    }
    
    // ============ Configuration ============
    
    function setDefaultMinTradeSize(uint256 _minSize) external onlyRole(ADMIN_ROLE) {
        defaultMinTradeSize = _minSize;
    }
    
    function setDefaultMaxPositionSize(uint256 _maxSize) external onlyRole(ADMIN_ROLE) {
        defaultMaxPositionSize = _maxSize;
    }
    
    function getHaltReason(bytes32 assetId) external view returns (string memory) {
        return _haltReasons[assetId];
    }
    
    function getAssetIdBySymbol(string calldata symbol) external view returns (bytes32) {
        return _symbolToAssetId[symbol];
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
