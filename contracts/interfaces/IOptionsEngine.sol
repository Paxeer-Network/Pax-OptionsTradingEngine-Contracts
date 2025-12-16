// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IOptionsEngine
 * @notice Core interface for options contracts management
 */
interface IOptionsEngine {
    
    enum OptionType { CALL, PUT }
    enum OptionStyle { EUROPEAN, AMERICAN }
    enum OptionState { ACTIVE, EXERCISED, EXPIRED, CANCELLED }
    enum SettlementType { CASH, PHYSICAL }
    
    struct Option {
        uint256 optionId;
        bytes32 underlyingAsset;    // Asset ID from oracle
        OptionType optionType;       // CALL or PUT
        OptionStyle style;           // EUROPEAN or AMERICAN
        uint256 strikePrice;         // Strike price (8 decimals)
        uint256 expiration;          // Expiration timestamp
        uint256 contractSize;        // Size per contract (underlying decimals)
        uint256 premium;             // Premium per contract (settlement token decimals)
        SettlementType settlement;   // Cash or physical settlement
        address settlementToken;     // Token used for settlement (e.g., USDC)
        OptionState state;
        uint256 createdAt;
        bytes32 seriesId;            // Option series identifier
    }
    
    struct OptionPosition {
        uint256 positionId;
        uint256 optionId;
        address holder;
        int256 quantity;             // Positive = long, negative = short (written)
        uint256 collateralAmount;    // Collateral locked (for writers)
        uint256 averagePrice;        // Average entry price
        uint256 openedAt;
        uint256 lastUpdatedAt;
    }
    
    struct OptionSeries {
        bytes32 seriesId;
        bytes32 underlyingAsset;
        uint256 expiration;
        uint256[] strikes;           // Available strike prices
        bool isActive;
    }
    
    // Events
    event OptionCreated(
        uint256 indexed optionId,
        bytes32 indexed underlyingAsset,
        OptionType optionType,
        uint256 strikePrice,
        uint256 expiration
    );
    
    event PositionOpened(
        uint256 indexed positionId,
        uint256 indexed optionId,
        address indexed holder,
        int256 quantity,
        uint256 premium
    );
    
    event PositionClosed(
        uint256 indexed positionId,
        address indexed holder,
        int256 quantity,
        uint256 pnl
    );
    
    event OptionExercised(
        uint256 indexed optionId,
        uint256 indexed positionId,
        address indexed holder,
        uint256 quantity,
        uint256 payoff
    );
    
    event OptionExpired(uint256 indexed optionId, uint256 settlementPrice);
    event OptionSeriesCreated(bytes32 indexed seriesId, bytes32 indexed underlyingAsset);
    
    // Option creation
    function createOption(
        bytes32 underlyingAsset,
        OptionType optionType,
        OptionStyle style,
        uint256 strikePrice,
        uint256 expiration,
        uint256 contractSize,
        SettlementType settlement,
        address settlementToken
    ) external returns (uint256 optionId);
    
    function createOptionSeries(
        bytes32 underlyingAsset,
        uint256 expiration,
        uint256[] calldata strikes
    ) external returns (bytes32 seriesId);
    
    // Position management
    function openPosition(
        uint256 optionId,
        int256 quantity,
        uint256 maxPremium
    ) external returns (uint256 positionId);
    
    function closePosition(
        uint256 positionId,
        uint256 quantity,
        uint256 minPremium
    ) external returns (uint256 pnl);
    
    function writeOption(
        uint256 optionId,
        uint256 quantity,
        uint256 collateralAmount
    ) external returns (uint256 positionId);
    
    // Exercise and settlement
    function exercise(uint256 positionId, uint256 quantity) external returns (uint256 payoff);
    function settleExpired(uint256 optionId) external;
    function batchSettle(uint256[] calldata optionIds) external;
    
    // Queries
    function getOption(uint256 optionId) external view returns (Option memory);
    function getPosition(uint256 positionId) external view returns (OptionPosition memory);
    function getPositionsByHolder(address holder) external view returns (OptionPosition[] memory);
    function getOptionsByAsset(bytes32 assetId) external view returns (Option[] memory);
    function getOptionSeries(bytes32 seriesId) external view returns (OptionSeries memory);
    
    // Pricing
    function calculatePremium(uint256 optionId) external view returns (uint256);
    function calculateIntrinsicValue(uint256 optionId) external view returns (uint256);
    function calculateTimeValue(uint256 optionId) external view returns (uint256);
    function getOptionGreeks(uint256 optionId) external view returns (
        int256 delta,
        int256 gamma,
        int256 theta,
        int256 vega,
        int256 rho
    );
}
