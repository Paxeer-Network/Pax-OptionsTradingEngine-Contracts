// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "../interfaces/ICollateralManager.sol";
import "../interfaces/IOracle.sol";
import "../libraries/Errors.sol";

/**
 * @title CollateralManager
 * @notice Manages collateral deposits, withdrawals, and margin requirements
 */
contract CollateralManager is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    ICollateralManager 
{
    using SafeERC20 for IERC20;
    
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant LIQUIDATOR_ROLE = keccak256("LIQUIDATOR_ROLE");
    bytes32 public constant OPTIONS_ENGINE_ROLE = keccak256("OPTIONS_ENGINE_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    // External contracts
    IOracle public priceOracle;
    
    // Collateral configuration
    mapping(address => CollateralConfig) private _collateralConfigs;
    address[] private _acceptedTokens;
    
    // Account balances
    mapping(address => mapping(address => uint256)) private _balances; // account => token => amount
    mapping(address => mapping(uint256 => uint256)) private _lockedCollateral; // account => positionId => amount
    mapping(address => uint256) private _totalLocked; // account => total locked
    
    // Margin requirements per asset
    mapping(bytes32 => MarginRequirement) private _marginRequirements;
    
    // Position margin tracking
    mapping(uint256 => PositionMargin) private _positionMargins;
    
    // Default margin parameters (basis points)
    uint256 public defaultInitialMargin;
    uint256 public defaultMaintenanceMargin;
    uint256 public defaultLiquidationMargin;
    
    // Liquidation parameters
    uint256 public liquidationPenalty; // Basis points
    uint256 public liquidatorReward;   // Basis points
    
    // Settlement token (e.g., USDC)
    address public settlementToken;
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
    
    function initialize(
        address admin,
        address _priceOracle,
        address _settlementToken
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
        _grantRole(LIQUIDATOR_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        priceOracle = IOracle(_priceOracle);
        settlementToken = _settlementToken;
        
        // Default margin requirements
        defaultInitialMargin = 2000;      // 20%
        defaultMaintenanceMargin = 1500;  // 15%
        defaultLiquidationMargin = 1000;  // 10%
        
        // Liquidation parameters
        liquidationPenalty = 500;  // 5%
        liquidatorReward = 250;    // 2.5%
        
        // Add settlement token as accepted collateral
        _addCollateralToken(_settlementToken, 0, 10000); // No haircut for stablecoin
    }
    
    // ============ Deposit & Withdrawal ============
    
    function deposit(address token, uint256 amount) external override nonReentrant whenNotPaused {
        _deposit(msg.sender, token, amount);
    }
    
    function depositFor(
        address account,
        address token,
        uint256 amount
    ) external override nonReentrant whenNotPaused {
        _deposit(account, token, amount);
    }
    
    function _deposit(address account, address token, uint256 amount) internal {
        if (amount == 0) revert Errors.ZeroAmount();
        if (!_collateralConfigs[token].isAccepted) revert Errors.CollateralNotAccepted();
        
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        _balances[account][token] += amount;
        
        uint256 valueUSD = _getValueUSD(token, amount);
        emit CollateralDeposited(account, token, amount, valueUSD);
    }
    
    function withdraw(address token, uint256 amount) external override nonReentrant whenNotPaused {
        _withdraw(msg.sender, msg.sender, token, amount);
    }
    
    function withdrawTo(
        address recipient,
        address token,
        uint256 amount
    ) external override nonReentrant whenNotPaused {
        _withdraw(msg.sender, recipient, token, amount);
    }
    
    function _withdraw(address account, address recipient, address token, uint256 amount) internal {
        if (amount == 0) revert Errors.ZeroAmount();
        if (_balances[account][token] < amount) revert Errors.InsufficientBalance();
        
        // Check if withdrawal would breach margin requirements
        uint256 available = getAvailableCollateral(account);
        uint256 withdrawValue = _getValueUSD(token, amount);
        if (withdrawValue > available) revert Errors.WithdrawalExceedsAvailable();
        
        _balances[account][token] -= amount;
        IERC20(token).safeTransfer(recipient, amount);
        
        emit CollateralWithdrawn(account, token, amount);
    }
    
    // ============ Collateral Locking ============
    
    function lockCollateral(
        address account,
        uint256 positionId,
        uint256 amount
    ) external override onlyRole(OPTIONS_ENGINE_ROLE) {
        if (amount == 0) revert Errors.ZeroAmount();
        
        uint256 available = getAvailableCollateral(account);
        if (amount > available) revert Errors.InsufficientCollateral();
        
        _lockedCollateral[account][positionId] += amount;
        _totalLocked[account] += amount;
        
        emit CollateralLocked(account, positionId, amount);
    }
    
    function releaseCollateral(
        address account,
        uint256 positionId,
        uint256 amount
    ) external override onlyRole(OPTIONS_ENGINE_ROLE) {
        uint256 locked = _lockedCollateral[account][positionId];
        if (amount > locked) revert Errors.InsufficientCollateral();
        
        _lockedCollateral[account][positionId] -= amount;
        _totalLocked[account] -= amount;
        
        emit CollateralReleased(account, positionId, amount);
    }
    
    function adjustLockedCollateral(
        address account,
        uint256 positionId,
        int256 delta
    ) external override onlyRole(OPTIONS_ENGINE_ROLE) {
        if (delta > 0) {
            uint256 available = getAvailableCollateral(account);
            if (uint256(delta) > available) revert Errors.InsufficientCollateral();
            
            _lockedCollateral[account][positionId] += uint256(delta);
            _totalLocked[account] += uint256(delta);
        } else if (delta < 0) {
            uint256 amount = uint256(-delta);
            uint256 locked = _lockedCollateral[account][positionId];
            if (amount > locked) amount = locked;
            
            _lockedCollateral[account][positionId] -= amount;
            _totalLocked[account] -= amount;
        }
    }
    
    // ============ Margin Calculations ============
    
    function calculateInitialMargin(
        bytes32 assetId,
        uint256 optionId,
        int256 quantity,
        bool isWrite
    ) external view override returns (uint256) {
        MarginRequirement storage req = _marginRequirements[assetId];
        uint256 marginRate = req.initialMargin > 0 ? req.initialMargin : defaultInitialMargin;
        
        // Get option notional value (would integrate with options engine)
        // For now, use a simplified calculation
        uint256 notionalValue = _calculateNotionalValue(assetId, quantity);
        
        if (isWrite) {
            // Writers need higher margin
            return (notionalValue * marginRate * 2) / 10000;
        }
        
        // Long positions only need premium
        return (notionalValue * marginRate) / 10000;
    }
    
    function calculateMaintenanceMargin(
        address account,
        uint256 positionId
    ) external view override returns (uint256) {
        PositionMargin storage pm = _positionMargins[positionId];
        if (pm.positionId == 0) return 0;
        
        return pm.requiredMargin;
    }
    
    function getMarginLevel(address account) external view override returns (uint256) {
        uint256 totalValue = getTotalCollateralValue(account);
        uint256 locked = _totalLocked[account];
        
        if (locked == 0) return type(uint256).max;
        
        return (totalValue * 10000) / locked;
    }
    
    function getPositionMargin(uint256 positionId) external view override returns (PositionMargin memory) {
        return _positionMargins[positionId];
    }
    
    function _calculateNotionalValue(bytes32 assetId, int256 quantity) internal view returns (uint256) {
        (uint256 price,) = priceOracle.getPrice(assetId);
        uint256 absQuantity = quantity >= 0 ? uint256(quantity) : uint256(-quantity);
        return (price * absQuantity) / 1e8;
    }
    
    // ============ Account Queries ============
    
    function getCollateralBalance(
        address account,
        address token
    ) external view override returns (uint256) {
        return _balances[account][token];
    }
    
    function getTotalCollateralValue(address account) public view override returns (uint256) {
        uint256 totalValue = 0;
        
        for (uint256 i = 0; i < _acceptedTokens.length; i++) {
            address token = _acceptedTokens[i];
            uint256 balance = _balances[account][token];
            if (balance > 0) {
                uint256 value = _getValueUSD(token, balance);
                uint256 haircut = _collateralConfigs[token].haircut;
                // Apply haircut
                totalValue += (value * (10000 - haircut)) / 10000;
            }
        }
        
        return totalValue;
    }
    
    function getAvailableCollateral(address account) public view override returns (uint256) {
        uint256 total = getTotalCollateralValue(account);
        uint256 locked = _totalLocked[account];
        
        return total > locked ? total - locked : 0;
    }
    
    function getLockedCollateral(address account) external view override returns (uint256) {
        return _totalLocked[account];
    }
    
    function _getValueUSD(address token, uint256 amount) internal view returns (uint256) {
        // For stablecoins, assume 1:1 USD value
        if (token == settlementToken) {
            return amount;
        }
        
        // Get price from oracle
        bytes32 assetId = keccak256(abi.encodePacked(token));
        try priceOracle.getPrice(assetId) returns (uint256 price, uint256) {
            uint8 decimals = _collateralConfigs[token].decimals;
            return (amount * price) / (10 ** decimals);
        } catch {
            return 0;
        }
    }
    
    // ============ Liquidation ============
    
    function isLiquidatable(address account) public view override returns (bool) {
        uint256 totalValue = getTotalCollateralValue(account);
        uint256 locked = _totalLocked[account];
        
        if (locked == 0) return false;
        
        uint256 marginLevel = (totalValue * 10000) / locked;
        return marginLevel < defaultLiquidationMargin;
    }
    
    function liquidate(
        address account,
        uint256 positionId
    ) external override onlyRole(LIQUIDATOR_ROLE) nonReentrant returns (uint256 seized) {
        if (!isLiquidatable(account)) revert Errors.NotLiquidatable();
        
        uint256 locked = _lockedCollateral[account][positionId];
        if (locked == 0) revert Errors.PositionNotFound();
        
        // Calculate liquidation amounts
        uint256 penalty = (locked * liquidationPenalty) / 10000;
        uint256 reward = (locked * liquidatorReward) / 10000;
        
        // Release position collateral
        _lockedCollateral[account][positionId] = 0;
        _totalLocked[account] -= locked;
        
        // Transfer reward to liquidator
        uint256 liquidatorAmount = locked + reward;
        if (_balances[account][settlementToken] >= liquidatorAmount) {
            _balances[account][settlementToken] -= liquidatorAmount;
            IERC20(settlementToken).safeTransfer(msg.sender, liquidatorAmount);
        }
        
        seized = locked;
        
        emit Liquidation(account, positionId, seized, msg.sender);
    }
    
    function batchLiquidate(
        address[] calldata accounts,
        uint256[] calldata positionIds
    ) external override onlyRole(LIQUIDATOR_ROLE) nonReentrant {
        require(accounts.length == positionIds.length, "Length mismatch");
        
        for (uint256 i = 0; i < accounts.length; i++) {
            if (isLiquidatable(accounts[i])) {
                try this.liquidate(accounts[i], positionIds[i]) {} catch {}
            }
        }
    }
    
    // ============ Configuration ============
    
    function setCollateralConfig(
        address token,
        uint256 haircut,
        uint256 maxUtilization
    ) external override onlyRole(ADMIN_ROLE) {
        if (!_collateralConfigs[token].isAccepted) {
            _addCollateralToken(token, haircut, maxUtilization);
        } else {
            _collateralConfigs[token].haircut = haircut;
            _collateralConfigs[token].maxUtilization = maxUtilization;
        }
        
        emit CollateralConfigUpdated(token, haircut);
    }
    
    function _addCollateralToken(
        address token,
        uint256 haircut,
        uint256 maxUtilization
    ) internal {
        uint8 decimals = 18; // Default, should query from token
        try IERC20Metadata(token).decimals() returns (uint8 dec) {
            decimals = dec;
        } catch {}
        
        _collateralConfigs[token] = CollateralConfig({
            token: token,
            haircut: haircut,
            maxUtilization: maxUtilization,
            isAccepted: true,
            decimals: decimals
        });
        
        _acceptedTokens.push(token);
    }
    
    function setMarginRequirements(
        bytes32 assetId,
        uint256 initialMargin,
        uint256 maintenanceMargin,
        uint256 liquidationMargin
    ) external override onlyRole(ADMIN_ROLE) {
        _marginRequirements[assetId] = MarginRequirement({
            initialMargin: initialMargin,
            maintenanceMargin: maintenanceMargin,
            liquidationMargin: liquidationMargin
        });
    }
    
    function getCollateralConfig(address token) external view override returns (CollateralConfig memory) {
        return _collateralConfigs[token];
    }
    
    function getMarginRequirements(bytes32 assetId) external view override returns (MarginRequirement memory) {
        return _marginRequirements[assetId];
    }
    
    function getAcceptedTokens() external view returns (address[] memory) {
        return _acceptedTokens;
    }
    
    // ============ Admin Functions ============
    
    function setPriceOracle(address _oracle) external onlyRole(ADMIN_ROLE) {
        priceOracle = IOracle(_oracle);
    }
    
    function setSettlementToken(address _token) external onlyRole(ADMIN_ROLE) {
        settlementToken = _token;
    }
    
    function setDefaultMargins(
        uint256 _initial,
        uint256 _maintenance,
        uint256 _liquidation
    ) external onlyRole(ADMIN_ROLE) {
        defaultInitialMargin = _initial;
        defaultMaintenanceMargin = _maintenance;
        defaultLiquidationMargin = _liquidation;
    }
    
    function setLiquidationParams(
        uint256 _penalty,
        uint256 _reward
    ) external onlyRole(ADMIN_ROLE) {
        liquidationPenalty = _penalty;
        liquidatorReward = _reward;
    }
    
    function grantOptionsEngineRole(address engine) external onlyRole(ADMIN_ROLE) {
        _grantRole(OPTIONS_ENGINE_ROLE, engine);
    }
    
    // ============ Emergency ============
    
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }
    
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
    
    function emergencyWithdraw(
        address token,
        address to,
        uint256 amount
    ) external onlyRole(ADMIN_ROLE) {
        IERC20(token).safeTransfer(to, amount);
    }
    
    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADER_ROLE) {}
}
