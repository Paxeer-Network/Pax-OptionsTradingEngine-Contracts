// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ICollateralManager
 * @notice Interface for managing collateral and margin requirements
 */
interface ICollateralManager {
    
    enum CollateralType { CASH, UNDERLYING, CROSS_MARGIN }
    
    struct CollateralConfig {
        address token;
        uint256 haircut;            // Haircut percentage in basis points
        uint256 maxUtilization;     // Max utilization ratio in basis points
        bool isAccepted;
        uint8 decimals;
    }
    
    struct CollateralAccount {
        address owner;
        mapping(address => uint256) balances;  // token => amount
        uint256 totalValueUSD;
        uint256 lockedValueUSD;
        uint256 availableValueUSD;
        uint256 marginLevel;        // Current margin level in basis points
    }
    
    struct MarginRequirement {
        uint256 initialMargin;      // Initial margin requirement (basis points)
        uint256 maintenanceMargin;  // Maintenance margin (basis points)
        uint256 liquidationMargin;  // Liquidation threshold (basis points)
    }
    
    struct PositionMargin {
        uint256 positionId;
        uint256 requiredMargin;
        uint256 lockedCollateral;
        uint256 marginLevel;
        bool isLiquidatable;
    }
    
    // Events
    event CollateralDeposited(
        address indexed account,
        address indexed token,
        uint256 amount,
        uint256 valueUSD
    );
    
    event CollateralWithdrawn(
        address indexed account,
        address indexed token,
        uint256 amount
    );
    
    event CollateralLocked(
        address indexed account,
        uint256 indexed positionId,
        uint256 amount
    );
    
    event CollateralReleased(
        address indexed account,
        uint256 indexed positionId,
        uint256 amount
    );
    
    event MarginCall(
        address indexed account,
        uint256 currentMargin,
        uint256 requiredMargin
    );
    
    event Liquidation(
        address indexed account,
        uint256 indexed positionId,
        uint256 collateralSeized,
        address indexed liquidator
    );
    
    event CollateralConfigUpdated(address indexed token, uint256 haircut);
    
    // Deposit and withdrawal
    function deposit(address token, uint256 amount) external;
    function depositFor(address account, address token, uint256 amount) external;
    function withdraw(address token, uint256 amount) external;
    function withdrawTo(address recipient, address token, uint256 amount) external;
    
    // Collateral locking
    function lockCollateral(address account, uint256 positionId, uint256 amount) external;
    function releaseCollateral(address account, uint256 positionId, uint256 amount) external;
    function adjustLockedCollateral(address account, uint256 positionId, int256 delta) external;
    
    // Margin calculations
    function calculateInitialMargin(
        bytes32 assetId,
        uint256 optionId,
        int256 quantity,
        bool isWrite
    ) external view returns (uint256);
    
    function calculateMaintenanceMargin(
        address account,
        uint256 positionId
    ) external view returns (uint256);
    
    function getMarginLevel(address account) external view returns (uint256);
    function getPositionMargin(uint256 positionId) external view returns (PositionMargin memory);
    
    // Account queries
    function getCollateralBalance(address account, address token) external view returns (uint256);
    function getTotalCollateralValue(address account) external view returns (uint256);
    function getAvailableCollateral(address account) external view returns (uint256);
    function getLockedCollateral(address account) external view returns (uint256);
    
    // Liquidation
    function isLiquidatable(address account) external view returns (bool);
    function liquidate(address account, uint256 positionId) external returns (uint256 seized);
    function batchLiquidate(address[] calldata accounts, uint256[] calldata positionIds) external;
    
    // Configuration
    function setCollateralConfig(
        address token,
        uint256 haircut,
        uint256 maxUtilization
    ) external;
    
    function setMarginRequirements(
        bytes32 assetId,
        uint256 initialMargin,
        uint256 maintenanceMargin,
        uint256 liquidationMargin
    ) external;
    
    function getCollateralConfig(address token) external view returns (CollateralConfig memory);
    function getMarginRequirements(bytes32 assetId) external view returns (MarginRequirement memory);
}
