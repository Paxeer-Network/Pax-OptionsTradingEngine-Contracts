// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "../interfaces/IOracle.sol";
import "../libraries/Errors.sol";

/**
 * @title PriceOracle
 * @notice Oracle system for pushing off-chain prices on-chain for tokenized stocks and cryptos
 * @dev Supports multiple oracle nodes, TWAP calculations, and historical price storage
 */
contract PriceOracle is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    IOracle 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant ORACLE_NODE_ROLE = keccak256("ORACLE_NODE_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // Price storage
    mapping(bytes32 => PriceData) private _latestPrices;
    mapping(bytes32 => AssetConfig) private _assetConfigs;
    mapping(bytes32 => mapping(uint256 => uint256)) private _historicalPrices; // assetId => timestamp => price
    mapping(bytes32 => uint256[]) private _priceTimestamps; // For TWAP calculation
    mapping(bytes32 => uint256) private _impliedVolatility;
    
    // Round data for Chainlink compatibility
    mapping(bytes32 => uint80) private _latestRound;
    mapping(bytes32 => mapping(uint80 => RoundData)) private _rounds;
    
    struct RoundData {
        int256 answer;
        uint256 startedAt;
        uint256 updatedAt;
        uint80 answeredInRound;
    }
    
    // Supported assets
    bytes32[] private _supportedAssets;
    mapping(bytes32 => uint256) private _assetIndex;
    
    // Oracle nodes
    address[] private _oracleNodes;
    mapping(address => bool) private _isOracleNode;
    
    // Configuration
    uint256 public defaultHeartbeat;
    uint256 public defaultDeviationThreshold;
    uint256 public maxHistoricalPrices;
    uint256 public twapWindow;
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
    
    function initialize(address admin) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        defaultHeartbeat = 3600; // 1 hour
        defaultDeviationThreshold = 500; // 5%
        maxHistoricalPrices = 1000;
        twapWindow = 3600; // 1 hour TWAP
    }
    
    // ============ Price Updates ============
    
    /**
     * @notice Update price for a single asset
     * @param assetId Asset identifier
     * @param price New price (8 decimals)
     */
    function updatePrice(
        bytes32 assetId, 
        uint256 price
    ) external onlyRole(ORACLE_NODE_ROLE) whenNotPaused {
        _updatePrice(assetId, price, block.timestamp);
    }
    
    /**
     * @notice Update price with custom timestamp
     * @param assetId Asset identifier
     * @param price New price (8 decimals)
     * @param timestamp Price timestamp
     */
    function updatePriceWithTimestamp(
        bytes32 assetId,
        uint256 price,
        uint256 timestamp
    ) external onlyRole(ORACLE_NODE_ROLE) whenNotPaused {
        require(timestamp <= block.timestamp, "Future timestamp");
        require(timestamp >= block.timestamp - 300, "Timestamp too old"); // Max 5 min delay
        _updatePrice(assetId, price, timestamp);
    }
    
    /**
     * @notice Batch update prices
     * @param assetIds Array of asset identifiers
     * @param prices Array of prices
     */
    function batchUpdatePrices(
        bytes32[] calldata assetIds,
        uint256[] calldata prices
    ) external onlyRole(ORACLE_NODE_ROLE) whenNotPaused {
        require(assetIds.length == prices.length, "Length mismatch");
        
        for (uint256 i = 0; i < assetIds.length; i++) {
            _updatePrice(assetIds[i], prices[i], block.timestamp);
        }
    }
    
    /**
     * @notice Update price with signature verification (for off-chain oracle)
     * @param assetId Asset identifier
     * @param price New price
     * @param timestamp Price timestamp
     * @param v Signature v
     * @param r Signature r
     * @param s Signature s
     */
    function updatePriceWithSignature(
        bytes32 assetId,
        uint256 price,
        uint256 timestamp,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external whenNotPaused {
        bytes32 messageHash = keccak256(abi.encodePacked(assetId, price, timestamp));
        bytes32 ethSignedHash = keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", messageHash));
        address signer = ecrecover(ethSignedHash, v, r, s);
        
        if (!hasRole(ORACLE_NODE_ROLE, signer)) revert Errors.OracleNodeNotAuthorized();
        if (timestamp > block.timestamp || timestamp < block.timestamp - 300) {
            revert Errors.SignatureExpired();
        }
        
        _updatePrice(assetId, price, timestamp);
    }
    
    function _updatePrice(bytes32 assetId, uint256 price, uint256 timestamp) internal {
        AssetConfig storage config = _assetConfigs[assetId];
        if (!config.isActive) revert Errors.AssetNotSupported();
        if (price == 0) revert Errors.PriceNotPositive();
        
        // Check deviation threshold
        PriceData storage currentPrice = _latestPrices[assetId];
        if (currentPrice.price > 0) {
            uint256 deviation = _calculateDeviation(currentPrice.price, price);
            if (deviation > config.deviationThreshold) {
                // Flag as potentially invalid but still update
                _latestPrices[assetId] = PriceData({
                    price: price,
                    timestamp: timestamp,
                    confidence: deviation,
                    isValid: false
                });
            } else {
                _latestPrices[assetId] = PriceData({
                    price: price,
                    timestamp: timestamp,
                    confidence: deviation,
                    isValid: true
                });
            }
        } else {
            _latestPrices[assetId] = PriceData({
                price: price,
                timestamp: timestamp,
                confidence: 0,
                isValid: true
            });
        }
        
        // Store historical price
        _storeHistoricalPrice(assetId, price, timestamp);
        
        // Update round data
        _updateRoundData(assetId, int256(price), timestamp);
        
        emit PriceUpdated(assetId, price, timestamp, msg.sender);
    }
    
    function _storeHistoricalPrice(bytes32 assetId, uint256 price, uint256 timestamp) internal {
        _historicalPrices[assetId][timestamp] = price;
        _priceTimestamps[assetId].push(timestamp);
        
        // Limit stored prices
        if (_priceTimestamps[assetId].length > maxHistoricalPrices) {
            uint256 oldTimestamp = _priceTimestamps[assetId][0];
            delete _historicalPrices[assetId][oldTimestamp];
            // Shift array (gas intensive but acceptable for your use case)
            for (uint256 i = 0; i < _priceTimestamps[assetId].length - 1; i++) {
                _priceTimestamps[assetId][i] = _priceTimestamps[assetId][i + 1];
            }
            _priceTimestamps[assetId].pop();
        }
    }
    
    function _updateRoundData(bytes32 assetId, int256 price, uint256 timestamp) internal {
        uint80 newRound = _latestRound[assetId] + 1;
        _latestRound[assetId] = newRound;
        
        _rounds[assetId][newRound] = RoundData({
            answer: price,
            startedAt: timestamp,
            updatedAt: timestamp,
            answeredInRound: newRound
        });
    }
    
    function _calculateDeviation(uint256 oldPrice, uint256 newPrice) internal pure returns (uint256) {
        if (oldPrice == 0) return 0;
        uint256 diff = oldPrice > newPrice ? oldPrice - newPrice : newPrice - oldPrice;
        return (diff * 10000) / oldPrice;
    }
    
    // ============ Price Retrieval ============
    
    function getPrice(bytes32 assetId) external view override returns (uint256 price, uint256 timestamp) {
        PriceData storage data = _latestPrices[assetId];
        if (!_assetConfigs[assetId].isActive) revert Errors.AssetNotSupported();
        return (data.price, data.timestamp);
    }
    
    function getPriceData(bytes32 assetId) external view override returns (PriceData memory) {
        if (!_assetConfigs[assetId].isActive) revert Errors.AssetNotSupported();
        return _latestPrices[assetId];
    }
    
    function getLatestRoundData(bytes32 assetId) external view override returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    ) {
        uint80 latestRound = _latestRound[assetId];
        RoundData storage round = _rounds[assetId][latestRound];
        return (latestRound, round.answer, round.startedAt, round.updatedAt, round.answeredInRound);
    }
    
    function getPrices(bytes32[] calldata assetIds) external view override returns (PriceData[] memory) {
        PriceData[] memory prices = new PriceData[](assetIds.length);
        for (uint256 i = 0; i < assetIds.length; i++) {
            prices[i] = _latestPrices[assetIds[i]];
        }
        return prices;
    }
    
    function isPriceValid(bytes32 assetId) external view override returns (bool) {
        PriceData storage data = _latestPrices[assetId];
        AssetConfig storage config = _assetConfigs[assetId];
        
        if (!config.isActive) return false;
        if (!data.isValid) return false;
        if (block.timestamp - data.timestamp > config.heartbeat) return false;
        
        return true;
    }
    
    function isPriceStale(bytes32 assetId) external view override returns (bool) {
        PriceData storage data = _latestPrices[assetId];
        AssetConfig storage config = _assetConfigs[assetId];
        return block.timestamp - data.timestamp > config.heartbeat;
    }
    
    // ============ Historical & TWAP ============
    
    function getHistoricalPrice(bytes32 assetId, uint256 timestamp) external view override returns (uint256) {
        return _historicalPrices[assetId][timestamp];
    }
    
    function getTWAP(bytes32 assetId, uint256 period) external view override returns (uint256) {
        uint256[] storage timestamps = _priceTimestamps[assetId];
        if (timestamps.length == 0) return 0;
        
        uint256 startTime = block.timestamp - period;
        uint256 totalWeight = 0;
        uint256 weightedSum = 0;
        
        for (uint256 i = timestamps.length; i > 0; i--) {
            uint256 ts = timestamps[i - 1];
            if (ts < startTime) break;
            
            uint256 price = _historicalPrices[assetId][ts];
            uint256 weight = 1;
            
            if (i < timestamps.length) {
                weight = timestamps[i] - ts;
            } else {
                weight = block.timestamp - ts;
            }
            
            weightedSum += price * weight;
            totalWeight += weight;
        }
        
        if (totalWeight == 0) return _latestPrices[assetId].price;
        return weightedSum / totalWeight;
    }
    
    // ============ Volatility ============
    
    function getImpliedVolatility(bytes32 assetId) external view override returns (uint256) {
        return _impliedVolatility[assetId];
    }
    
    function getHistoricalVolatility(bytes32 assetId, uint256 period) external view override returns (uint256) {
        uint256[] storage timestamps = _priceTimestamps[assetId];
        if (timestamps.length < 2) return 0;
        
        uint256 startTime = block.timestamp - period;
        uint256[] memory returns_ = new uint256[](timestamps.length);
        uint256 returnCount = 0;
        uint256 sumReturns = 0;
        
        for (uint256 i = 1; i < timestamps.length; i++) {
            if (timestamps[i] < startTime) continue;
            
            uint256 price1 = _historicalPrices[assetId][timestamps[i - 1]];
            uint256 price2 = _historicalPrices[assetId][timestamps[i]];
            
            if (price1 > 0 && price2 > 0) {
                uint256 ret = price2 > price1 
                    ? ((price2 - price1) * 1e18) / price1
                    : ((price1 - price2) * 1e18) / price1;
                returns_[returnCount] = ret;
                sumReturns += ret;
                returnCount++;
            }
        }
        
        if (returnCount < 2) return 0;
        
        uint256 mean = sumReturns / returnCount;
        uint256 sumSquaredDiff = 0;
        
        for (uint256 i = 0; i < returnCount; i++) {
            uint256 diff = returns_[i] > mean ? returns_[i] - mean : mean - returns_[i];
            sumSquaredDiff += (diff * diff) / 1e18;
        }
        
        uint256 variance = sumSquaredDiff / (returnCount - 1);
        // Annualize (assume daily data, multiply by sqrt(365))
        return _sqrt(variance) * 19; // Approximate sqrt(365) ≈ 19
    }
    
    function updateImpliedVolatility(bytes32 assetId, uint256 iv) external onlyRole(ORACLE_NODE_ROLE) {
        _impliedVolatility[assetId] = iv;
    }
    
    // ============ Asset Management ============
    
    function addAsset(
        bytes32 assetId,
        string calldata symbol,
        uint8 assetType,
        uint256 heartbeat,
        uint256 deviationThreshold
    ) external onlyRole(ADMIN_ROLE) {
        require(!_assetConfigs[assetId].isActive, "Asset exists");
        
        _assetConfigs[assetId] = AssetConfig({
            assetId: assetId,
            symbol: symbol,
            assetType: assetType,
            heartbeat: heartbeat > 0 ? heartbeat : defaultHeartbeat,
            deviationThreshold: deviationThreshold > 0 ? deviationThreshold : defaultDeviationThreshold,
            isActive: true
        });
        
        _assetIndex[assetId] = _supportedAssets.length;
        _supportedAssets.push(assetId);
        
        emit AssetAdded(assetId, symbol, assetType);
    }
    
    function removeAsset(bytes32 assetId) external onlyRole(ADMIN_ROLE) {
        require(_assetConfigs[assetId].isActive, "Asset not found");
        
        _assetConfigs[assetId].isActive = false;
        emit AssetRemoved(assetId);
    }
    
    function updateAssetConfig(
        bytes32 assetId,
        uint256 heartbeat,
        uint256 deviationThreshold
    ) external onlyRole(ADMIN_ROLE) {
        require(_assetConfigs[assetId].isActive, "Asset not found");
        
        if (heartbeat > 0) _assetConfigs[assetId].heartbeat = heartbeat;
        if (deviationThreshold > 0) _assetConfigs[assetId].deviationThreshold = deviationThreshold;
        
        emit AssetConfigUpdated(assetId);
    }
    
    function getAssetConfig(bytes32 assetId) external view override returns (AssetConfig memory) {
        return _assetConfigs[assetId];
    }
    
    function isAssetSupported(bytes32 assetId) external view override returns (bool) {
        return _assetConfigs[assetId].isActive;
    }
    
    function getSupportedAssets() external view override returns (bytes32[] memory) {
        return _supportedAssets;
    }
    
    // ============ Oracle Node Management ============
    
    function addOracleNode(address node) external onlyRole(ADMIN_ROLE) {
        require(!_isOracleNode[node], "Already node");
        _grantRole(ORACLE_NODE_ROLE, node);
        _oracleNodes.push(node);
        _isOracleNode[node] = true;
        emit OracleNodeAdded(node);
    }
    
    function removeOracleNode(address node) external onlyRole(ADMIN_ROLE) {
        require(_isOracleNode[node], "Not a node");
        _revokeRole(ORACLE_NODE_ROLE, node);
        _isOracleNode[node] = false;
        emit OracleNodeRemoved(node);
    }
    
    function getOracleNodes() external view returns (address[] memory) {
        return _oracleNodes;
    }
    
    // ============ Configuration ============
    
    function setDefaultHeartbeat(uint256 _heartbeat) external onlyRole(ADMIN_ROLE) {
        defaultHeartbeat = _heartbeat;
    }
    
    function setDefaultDeviationThreshold(uint256 _threshold) external onlyRole(ADMIN_ROLE) {
        defaultDeviationThreshold = _threshold;
    }
    
    function setMaxHistoricalPrices(uint256 _max) external onlyRole(ADMIN_ROLE) {
        maxHistoricalPrices = _max;
    }
    
    function setTwapWindow(uint256 _window) external onlyRole(ADMIN_ROLE) {
        twapWindow = _window;
    }
    
    // ============ Emergency ============
    
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }
    
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
    
    // ============ Internal Helpers ============
    
    function _sqrt(uint256 x) internal pure returns (uint256) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        uint256 y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
        return y;
    }
    
    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADER_ROLE) {}
}
