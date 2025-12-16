// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "../libraries/OptionsMath.sol";

/**
 * @title VolatilityOracle
 * @notice Oracle for implied volatility surfaces and term structure
 * @dev Stores and interpolates IV data for options pricing
 */
contract VolatilityOracle is 
    Initializable,
    AccessControlUpgradeable,
    UUPSUpgradeable 
{
    using OptionsMath for uint256;
    
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant UPDATER_ROLE = keccak256("UPDATER_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // Volatility surface: asset => expiry => strike => IV
    mapping(bytes32 => mapping(uint256 => mapping(uint256 => uint256))) private _ivSurface;
    
    // ATM volatility by expiry
    mapping(bytes32 => mapping(uint256 => uint256)) private _atmVolatility;
    
    // Volatility smile parameters (for interpolation)
    struct SmileParams {
        uint256 atmVol;         // At-the-money volatility (18 decimals)
        int256 skew;            // Skew parameter (18 decimals)
        uint256 kurtosis;       // Kurtosis/smile curvature (18 decimals)
        uint256 timestamp;
    }
    
    mapping(bytes32 => mapping(uint256 => SmileParams)) private _smileParams;
    
    // Term structure parameters
    struct TermStructure {
        uint256 shortTermVol;   // < 30 days
        uint256 midTermVol;     // 30-90 days
        uint256 longTermVol;    // > 90 days
        uint256 meanReversion;  // Mean reversion speed
        uint256 longTermMean;   // Long-term mean volatility
    }
    
    mapping(bytes32 => TermStructure) private _termStructure;
    
    // Historical realized volatility
    mapping(bytes32 => mapping(uint256 => uint256)) private _realizedVol; // period => vol
    
    // Supported expiries per asset
    mapping(bytes32 => uint256[]) private _supportedExpiries;
    
    // Standard strikes per expiry (as percentage of spot, e.g., 80%, 90%, 100%, 110%, 120%)
    uint256[] private _standardStrikes;
    
    event VolatilitySurfaceUpdated(bytes32 indexed assetId, uint256 indexed expiry);
    event SmileParamsUpdated(bytes32 indexed assetId, uint256 indexed expiry);
    event TermStructureUpdated(bytes32 indexed assetId);
    event RealizedVolUpdated(bytes32 indexed assetId, uint256 period, uint256 vol);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
    
    function initialize(address admin) external initializer {
        __AccessControl_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(UPDATER_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        // Initialize standard strikes (percentage of spot * 100)
        _standardStrikes = [8000, 9000, 9500, 10000, 10500, 11000, 12000]; // 80% to 120%
    }
    
    // ============ IV Surface Updates ============
    
    /**
     * @notice Update IV for a specific strike and expiry
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @param strike Strike price (8 decimals)
     * @param iv Implied volatility (18 decimals, e.g., 0.3e18 for 30%)
     */
    function updateIV(
        bytes32 assetId,
        uint256 expiry,
        uint256 strike,
        uint256 iv
    ) external onlyRole(UPDATER_ROLE) {
        require(iv > 0 && iv < 10e18, "Invalid IV"); // 0-1000% range
        _ivSurface[assetId][expiry][strike] = iv;
        emit VolatilitySurfaceUpdated(assetId, expiry);
    }
    
    /**
     * @notice Batch update IV surface
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @param strikes Array of strike prices
     * @param ivs Array of implied volatilities
     */
    function batchUpdateIV(
        bytes32 assetId,
        uint256 expiry,
        uint256[] calldata strikes,
        uint256[] calldata ivs
    ) external onlyRole(UPDATER_ROLE) {
        require(strikes.length == ivs.length, "Length mismatch");
        
        for (uint256 i = 0; i < strikes.length; i++) {
            require(ivs[i] > 0 && ivs[i] < 10e18, "Invalid IV");
            _ivSurface[assetId][expiry][strikes[i]] = ivs[i];
        }
        
        emit VolatilitySurfaceUpdated(assetId, expiry);
    }
    
    /**
     * @notice Update smile parameters for interpolation
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @param atmVol ATM volatility
     * @param skew Skew parameter
     * @param kurtosis Kurtosis parameter
     */
    function updateSmileParams(
        bytes32 assetId,
        uint256 expiry,
        uint256 atmVol,
        int256 skew,
        uint256 kurtosis
    ) external onlyRole(UPDATER_ROLE) {
        _smileParams[assetId][expiry] = SmileParams({
            atmVol: atmVol,
            skew: skew,
            kurtosis: kurtosis,
            timestamp: block.timestamp
        });
        
        _atmVolatility[assetId][expiry] = atmVol;
        emit SmileParamsUpdated(assetId, expiry);
    }
    
    /**
     * @notice Update term structure parameters
     * @param assetId Asset identifier
     * @param shortTermVol Short-term volatility
     * @param midTermVol Mid-term volatility
     * @param longTermVol Long-term volatility
     * @param meanReversion Mean reversion speed
     * @param longTermMean Long-term mean
     */
    function updateTermStructure(
        bytes32 assetId,
        uint256 shortTermVol,
        uint256 midTermVol,
        uint256 longTermVol,
        uint256 meanReversion,
        uint256 longTermMean
    ) external onlyRole(UPDATER_ROLE) {
        _termStructure[assetId] = TermStructure({
            shortTermVol: shortTermVol,
            midTermVol: midTermVol,
            longTermVol: longTermVol,
            meanReversion: meanReversion,
            longTermMean: longTermMean
        });
        
        emit TermStructureUpdated(assetId);
    }
    
    /**
     * @notice Update realized volatility
     * @param assetId Asset identifier
     * @param period Period in seconds (e.g., 7 days = 604800)
     * @param vol Realized volatility (18 decimals)
     */
    function updateRealizedVol(
        bytes32 assetId,
        uint256 period,
        uint256 vol
    ) external onlyRole(UPDATER_ROLE) {
        _realizedVol[assetId][period] = vol;
        emit RealizedVolUpdated(assetId, period, vol);
    }
    
    // ============ IV Retrieval ============
    
    /**
     * @notice Get IV for specific strike and expiry
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @param strike Strike price (8 decimals)
     * @return Implied volatility (18 decimals)
     */
    function getIV(
        bytes32 assetId,
        uint256 expiry,
        uint256 strike
    ) external view returns (uint256) {
        uint256 iv = _ivSurface[assetId][expiry][strike];
        
        // If exact IV not found, interpolate
        if (iv == 0) {
            return _interpolateIV(assetId, expiry, strike);
        }
        
        return iv;
    }
    
    /**
     * @notice Get ATM volatility for expiry
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @return ATM implied volatility
     */
    function getATMVol(bytes32 assetId, uint256 expiry) external view returns (uint256) {
        uint256 atmVol = _atmVolatility[assetId][expiry];
        
        if (atmVol == 0) {
            // Interpolate from term structure
            return _interpolateTermStructure(assetId, expiry);
        }
        
        return atmVol;
    }
    
    /**
     * @notice Get smile parameters
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @return params Smile parameters
     */
    function getSmileParams(
        bytes32 assetId,
        uint256 expiry
    ) external view returns (SmileParams memory) {
        return _smileParams[assetId][expiry];
    }
    
    /**
     * @notice Get term structure
     * @param assetId Asset identifier
     * @return Term structure parameters
     */
    function getTermStructure(bytes32 assetId) external view returns (TermStructure memory) {
        return _termStructure[assetId];
    }
    
    /**
     * @notice Get realized volatility
     * @param assetId Asset identifier
     * @param period Period in seconds
     * @return Realized volatility
     */
    function getRealizedVol(bytes32 assetId, uint256 period) external view returns (uint256) {
        return _realizedVol[assetId][period];
    }
    
    /**
     * @notice Get volatility risk premium (IV - RV)
     * @param assetId Asset identifier
     * @param expiry Expiration timestamp
     * @param period RV period
     * @return Volatility risk premium (can be negative)
     */
    function getVolRiskPremium(
        bytes32 assetId,
        uint256 expiry,
        uint256 period
    ) external view returns (int256) {
        uint256 iv = _atmVolatility[assetId][expiry];
        uint256 rv = _realizedVol[assetId][period];
        
        if (iv == 0 || rv == 0) return 0;
        
        return int256(iv) - int256(rv);
    }
    
    // ============ Interpolation ============
    
    /**
     * @notice Interpolate IV using smile parameters
     */
    function _interpolateIV(
        bytes32 assetId,
        uint256 expiry,
        uint256 strike
    ) internal view returns (uint256) {
        SmileParams storage params = _smileParams[assetId][expiry];
        
        if (params.atmVol == 0) {
            // Fall back to term structure
            return _interpolateTermStructure(assetId, expiry);
        }
        
        // Simple quadratic smile approximation
        // IV(K) = ATM + skew * moneyness + kurtosis * moneyness^2
        // moneyness = ln(K/S) approximated as (K-S)/S
        
        // For simplicity, use ATM vol as base
        // In production, you'd want spot price here
        uint256 atmStrike = strike; // Assume strike is roughly ATM for this approximation
        int256 moneyness = 0; // Simplified
        
        int256 skewContrib = (params.skew * moneyness) / 1e18;
        int256 kurtContrib = int256((params.kurtosis * uint256(moneyness * moneyness)) / 1e36);
        
        int256 iv = int256(params.atmVol) + skewContrib + kurtContrib;
        
        return iv > 0 ? uint256(iv) : params.atmVol;
    }
    
    /**
     * @notice Interpolate from term structure
     */
    function _interpolateTermStructure(
        bytes32 assetId,
        uint256 expiry
    ) internal view returns (uint256) {
        TermStructure storage ts = _termStructure[assetId];
        
        if (ts.shortTermVol == 0) return 0;
        
        uint256 daysToExpiry = (expiry - block.timestamp) / 1 days;
        
        if (daysToExpiry < 30) {
            return ts.shortTermVol;
        } else if (daysToExpiry < 90) {
            // Linear interpolation between short and mid term
            uint256 weight = ((daysToExpiry - 30) * 1e18) / 60;
            return ts.shortTermVol + ((ts.midTermVol - ts.shortTermVol) * weight) / 1e18;
        } else {
            // Linear interpolation between mid and long term
            uint256 weight = daysToExpiry > 180 ? 1e18 : ((daysToExpiry - 90) * 1e18) / 90;
            return ts.midTermVol + ((ts.longTermVol - ts.midTermVol) * weight) / 1e18;
        }
    }
    
    // ============ Admin Functions ============
    
    function addSupportedExpiry(bytes32 assetId, uint256 expiry) external onlyRole(ADMIN_ROLE) {
        _supportedExpiries[assetId].push(expiry);
    }
    
    function getSupportedExpiries(bytes32 assetId) external view returns (uint256[] memory) {
        return _supportedExpiries[assetId];
    }
    
    function setStandardStrikes(uint256[] calldata strikes) external onlyRole(ADMIN_ROLE) {
        _standardStrikes = strikes;
    }
    
    function getStandardStrikes() external view returns (uint256[] memory) {
        return _standardStrikes;
    }
    
    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADER_ROLE) {}
}
