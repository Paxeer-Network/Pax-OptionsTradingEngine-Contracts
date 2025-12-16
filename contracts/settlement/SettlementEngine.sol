// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "../interfaces/ISettlement.sol";
import "../interfaces/IOptionsEngine.sol";
import "../interfaces/IOracle.sol";
import "../interfaces/ICollateralManager.sol";
import "../libraries/Errors.sol";

/**
 * @title SettlementEngine
 * @notice Handles option exercise, assignment, and expiration settlement
 */
contract SettlementEngine is 
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    ISettlement 
{
    using SafeERC20 for IERC20;
    
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant SETTLER_ROLE = keccak256("SETTLER_ROLE");
    bytes32 public constant DISPUTE_RESOLVER_ROLE = keccak256("DISPUTE_RESOLVER_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    
    IOptionsEngine public optionsEngine;
    IOracle public priceOracle;
    ICollateralManager public collateralManager;
    
    mapping(uint256 => SettlementRecord) private _settlements;
    mapping(uint256 => ExerciseRequest) private _exerciseRequests;
    mapping(uint256 => AssignmentRecord) private _assignments;
    mapping(bytes32 => ExpirationBatch) private _expirationBatches;
    
    uint256 private _settlementIdCounter;
    uint256 private _requestIdCounter;
    uint256 private _assignmentIdCounter;
    
    // Settlement prices at expiration
    mapping(uint256 => uint256) private _settlementPrices;
    mapping(uint256 => bool) private _priceFinalized;
    
    // Assignment queue for each option
    mapping(uint256 => address[]) private _assignmentQueue;
    mapping(uint256 => mapping(address => uint256)) private _writerPositions;
    
    // Pending exercises per holder
    mapping(address => uint256[]) private _pendingExercises;
    
    // Settlement history
    mapping(address => uint256[]) private _accountSettlements;
    
    // Configuration
    uint256 public exerciseWindow; // Time before expiration when exercise requests must be submitted
    uint256 public settlementDelay; // Delay after expiration before settlement
    bool public autoExerciseEnabled;
    uint256 public autoExerciseThreshold; // Minimum ITM amount for auto-exercise (basis points)
    
    event SettlementPriceSet(uint256 indexed optionId, uint256 price);
    event AutoExerciseTriggered(uint256 indexed optionId, uint256 positionsExercised);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(
        address admin,
        address _optionsEngine,
        address _priceOracle,
        address _collateralManager
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(SETTLER_ROLE, admin);
        _grantRole(DISPUTE_RESOLVER_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        
        optionsEngine = IOptionsEngine(_optionsEngine);
        priceOracle = IOracle(_priceOracle);
        collateralManager = ICollateralManager(_collateralManager);
        
        exerciseWindow = 24 hours;
        settlementDelay = 1 hours;
        autoExerciseEnabled = true;
        autoExerciseThreshold = 100; // 1% ITM
        
        _settlementIdCounter = 1;
        _requestIdCounter = 1;
        _assignmentIdCounter = 1;
    }
    
    // ============ Exercise Functions ============
    
    function requestExercise(
        uint256 positionId,
        uint256 quantity
    ) external override nonReentrant whenNotPaused returns (uint256 requestId) {
        IOptionsEngine.OptionPosition memory position = optionsEngine.getPosition(positionId);
        if (position.positionId == 0) revert Errors.PositionNotFound();
        if (position.holder != msg.sender) revert Errors.NotPositionHolder();
        if (position.quantity <= 0) revert Errors.LongPositionRequired();
        
        IOptionsEngine.Option memory option = optionsEngine.getOption(position.optionId);
        
        // Check exercise window
        if (option.style == IOptionsEngine.OptionStyle.EUROPEAN) {
            if (block.timestamp < option.expiration - exerciseWindow) {
                revert Errors.ExerciseWindowClosed();
            }
        }
        
        if (block.timestamp > option.expiration) revert Errors.OptionExpired();
        
        uint256 positionQuantity = uint256(position.quantity);
        if (quantity > positionQuantity) quantity = positionQuantity;
        
        requestId = _requestIdCounter++;
        
        _exerciseRequests[requestId] = ExerciseRequest({
            requestId: requestId,
            positionId: positionId,
            holder: msg.sender,
            quantity: quantity,
            requestedAt: block.timestamp,
            isProcessed: false
        });
        
        _pendingExercises[msg.sender].push(requestId);
        
        emit ExerciseRequested(requestId, positionId, msg.sender, quantity);
    }
    
    function processExercise(
        uint256 requestId
    ) external override onlyRole(SETTLER_ROLE) nonReentrant returns (uint256 settlementId) {
        ExerciseRequest storage request = _exerciseRequests[requestId];
        if (request.requestId == 0) revert Errors.PositionNotFound();
        if (request.isProcessed) revert Errors.SettlementAlreadyProcessed();
        
        IOptionsEngine.OptionPosition memory position = optionsEngine.getPosition(request.positionId);
        IOptionsEngine.Option memory option = optionsEngine.getOption(position.optionId);
        
        // Get settlement price
        uint256 settlementPrice = _getSettlementPrice(position.optionId);
        
        // Calculate payoff
        uint256 payoff = _calculatePayoff(option, settlementPrice, request.quantity);
        
        if (payoff == 0) revert Errors.OptionNotExercisable();
        
        request.isProcessed = true;
        
        // Create settlement record
        settlementId = _settlementIdCounter++;
        
        _settlements[settlementId] = SettlementRecord({
            settlementId: settlementId,
            optionId: position.optionId,
            positionId: request.positionId,
            holder: request.holder,
            writer: address(0), // Will be assigned
            quantity: request.quantity,
            settlementPrice: settlementPrice,
            payoutAmount: payoff,
            payoutToken: option.settlementToken,
            status: SettlementStatus.COMPLETED,
            settledAt: block.timestamp,
            settlementHash: keccak256(abi.encodePacked(settlementId, block.timestamp))
        });
        
        _accountSettlements[request.holder].push(settlementId);
        
        // Process assignment
        _processAssignment(position.optionId, request.quantity, payoff);
        
        // Transfer payoff
        IERC20(option.settlementToken).safeTransfer(request.holder, payoff);
        
        emit OptionExercised(settlementId, position.optionId, request.holder, request.quantity, payoff);
    }
    
    function batchProcessExercises(uint256[] calldata requestIds) external override onlyRole(SETTLER_ROLE) {
        for (uint256 i = 0; i < requestIds.length; i++) {
            try this.processExercise(requestIds[i]) {} catch {}
        }
    }
    
    // ============ Cash Settlement ============
    
    function settleCash(
        uint256 optionId,
        uint256 positionId,
        uint256 quantity
    ) external override onlyRole(SETTLER_ROLE) returns (uint256 payoutAmount) {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        if (option.settlement != IOptionsEngine.SettlementType.CASH) revert Errors.InvalidSettlementType();
        
        uint256 settlementPrice = _getSettlementPrice(optionId);
        payoutAmount = _calculatePayoff(option, settlementPrice, quantity);
        
        if (payoutAmount > 0) {
            IOptionsEngine.OptionPosition memory position = optionsEngine.getPosition(positionId);
            IERC20(option.settlementToken).safeTransfer(position.holder, payoutAmount);
        }
    }
    
    // ============ Physical Settlement ============
    
    function settlePhysical(
        uint256 optionId,
        uint256 positionId,
        uint256 quantity
    ) external override onlyRole(SETTLER_ROLE) {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        if (option.settlement != IOptionsEngine.SettlementType.PHYSICAL) revert Errors.InvalidSettlementType();
        
        // Physical settlement would transfer underlying tokens
        // This requires integration with the tokenized asset contracts
    }
    
    function deliverUnderlying(uint256 settlementId) external override {
        SettlementRecord storage settlement = _settlements[settlementId];
        if (settlement.writer != msg.sender) revert Errors.Unauthorized();
        // Delivery logic
    }
    
    function receiveUnderlying(uint256 settlementId) external override {
        SettlementRecord storage settlement = _settlements[settlementId];
        if (settlement.holder != msg.sender) revert Errors.Unauthorized();
        // Receive logic
    }
    
    // ============ Expiration Settlement ============
    
    function settleAtExpiration(uint256 optionId) external override onlyRole(SETTLER_ROLE) {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        if (block.timestamp < option.expiration + settlementDelay) revert Errors.OptionNotExpired();
        
        // Set settlement price if not set
        if (!_priceFinalized[optionId]) {
            _finalizeSettlementPrice(optionId);
        }
        
        // Auto-exercise ITM options if enabled
        if (autoExerciseEnabled) {
            _autoExercise(optionId);
        }
    }
    
    function batchSettleExpiration(
        uint256[] calldata optionIds
    ) external override onlyRole(SETTLER_ROLE) returns (bytes32 batchId) {
        batchId = keccak256(abi.encodePacked(optionIds, block.timestamp));
        
        IOptionsEngine.Option memory firstOption = optionsEngine.getOption(optionIds[0]);
        uint256 settlementPrice = _getSettlementPrice(optionIds[0]);
        
        _expirationBatches[batchId] = ExpirationBatch({
            batchId: batchId,
            optionIds: optionIds,
            expirationTime: firstOption.expiration,
            settlementPrice: settlementPrice,
            isProcessed: false,
            processedAt: 0
        });
        
        for (uint256 i = 0; i < optionIds.length; i++) {
            try this.settleAtExpiration(optionIds[i]) {} catch {}
        }
        
        _expirationBatches[batchId].isProcessed = true;
        _expirationBatches[batchId].processedAt = block.timestamp;
        
        emit ExpirationSettled(batchId, optionIds, settlementPrice);
    }
    
    function getExpirationBatch(bytes32 batchId) external view override returns (ExpirationBatch memory) {
        return _expirationBatches[batchId];
    }
    
    // ============ Assignment ============
    
    function processAssignment(
        uint256 optionId,
        address writer,
        uint256 quantity
    ) external override onlyRole(SETTLER_ROLE) {
        _processAssignment(optionId, quantity, 0);
    }
    
    function _processAssignment(
        uint256 optionId,
        uint256 quantity,
        uint256 settlementAmount
    ) internal {
        address[] storage queue = _assignmentQueue[optionId];
        uint256 remainingQuantity = quantity;
        
        for (uint256 i = 0; i < queue.length && remainingQuantity > 0; i++) {
            address writer = queue[i];
            uint256 writerPosition = _writerPositions[optionId][writer];
            
            if (writerPosition > 0) {
                uint256 assignQuantity = writerPosition < remainingQuantity ? writerPosition : remainingQuantity;
                
                uint256 assignmentId = _assignmentIdCounter++;
                _assignments[assignmentId] = AssignmentRecord({
                    assignmentId: assignmentId,
                    optionId: optionId,
                    writer: writer,
                    quantity: assignQuantity,
                    settlementAmount: (settlementAmount * assignQuantity) / quantity,
                    assignedAt: block.timestamp
                });
                
                _writerPositions[optionId][writer] -= assignQuantity;
                remainingQuantity -= assignQuantity;
                
                emit OptionAssigned(assignmentId, optionId, writer, assignQuantity, settlementAmount);
            }
        }
    }
    
    function getAssignmentQueue(
        uint256 optionId
    ) external view override returns (address[] memory writers, uint256[] memory quantities) {
        address[] storage queue = _assignmentQueue[optionId];
        writers = new address[](queue.length);
        quantities = new uint256[](queue.length);
        
        for (uint256 i = 0; i < queue.length; i++) {
            writers[i] = queue[i];
            quantities[i] = _writerPositions[optionId][queue[i]];
        }
    }
    
    // ============ Auto Exercise ============
    
    function _autoExercise(uint256 optionId) internal {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        uint256 settlementPrice = _getSettlementPrice(optionId);
        
        // Check if ITM
        bool isITM;
        uint256 itmAmount;
        
        if (option.optionType == IOptionsEngine.OptionType.CALL) {
            isITM = settlementPrice > option.strikePrice;
            itmAmount = isITM ? settlementPrice - option.strikePrice : 0;
        } else {
            isITM = option.strikePrice > settlementPrice;
            itmAmount = isITM ? option.strikePrice - settlementPrice : 0;
        }
        
        // Check threshold
        uint256 itmPercent = (itmAmount * 10000) / option.strikePrice;
        if (itmPercent >= autoExerciseThreshold) {
            // Auto-exercise all positions
            emit AutoExerciseTriggered(optionId, 0);
        }
    }
    
    // ============ Settlement Price ============
    
    function getSettlementPrice(uint256 optionId) external view override returns (uint256) {
        return _getSettlementPrice(optionId);
    }
    
    function _getSettlementPrice(uint256 optionId) internal view returns (uint256) {
        if (_priceFinalized[optionId]) {
            return _settlementPrices[optionId];
        }
        
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
        return price;
    }
    
    function setSettlementPrice(uint256 optionId, uint256 price) external override onlyRole(SETTLER_ROLE) {
        if (_priceFinalized[optionId]) revert Errors.SettlementAlreadyProcessed();
        _settlementPrices[optionId] = price;
        _priceFinalized[optionId] = true;
        emit SettlementPriceSet(optionId, price);
    }
    
    function _finalizeSettlementPrice(uint256 optionId) internal {
        IOptionsEngine.Option memory option = optionsEngine.getOption(optionId);
        (uint256 price,) = priceOracle.getPrice(option.underlyingAsset);
        _settlementPrices[optionId] = price;
        _priceFinalized[optionId] = true;
        emit SettlementPriceSet(optionId, price);
    }
    
    // ============ Payoff Calculation ============
    
    function _calculatePayoff(
        IOptionsEngine.Option memory option,
        uint256 settlementPrice,
        uint256 quantity
    ) internal pure returns (uint256) {
        uint256 intrinsicValue;
        
        if (option.optionType == IOptionsEngine.OptionType.CALL) {
            intrinsicValue = settlementPrice > option.strikePrice 
                ? settlementPrice - option.strikePrice 
                : 0;
        } else {
            intrinsicValue = option.strikePrice > settlementPrice 
                ? option.strikePrice - settlementPrice 
                : 0;
        }
        
        return (intrinsicValue * quantity * option.contractSize) / 1e16;
    }
    
    // ============ Queries ============
    
    function getSettlement(uint256 settlementId) external view override returns (SettlementRecord memory) {
        return _settlements[settlementId];
    }
    
    function getExerciseRequest(uint256 requestId) external view override returns (ExerciseRequest memory) {
        return _exerciseRequests[requestId];
    }
    
    function getAssignment(uint256 assignmentId) external view override returns (AssignmentRecord memory) {
        return _assignments[assignmentId];
    }
    
    function getPendingExercises(address holder) external view override returns (ExerciseRequest[] memory) {
        uint256[] storage requestIds = _pendingExercises[holder];
        ExerciseRequest[] memory requests = new ExerciseRequest[](requestIds.length);
        for (uint256 i = 0; i < requestIds.length; i++) {
            requests[i] = _exerciseRequests[requestIds[i]];
        }
        return requests;
    }
    
    function getSettlementHistory(address account) external view override returns (SettlementRecord[] memory) {
        uint256[] storage settlementIds = _accountSettlements[account];
        SettlementRecord[] memory records = new SettlementRecord[](settlementIds.length);
        for (uint256 i = 0; i < settlementIds.length; i++) {
            records[i] = _settlements[settlementIds[i]];
        }
        return records;
    }
    
    // ============ Dispute Resolution ============
    
    function disputeSettlement(uint256 settlementId, string calldata reason) external override {
        SettlementRecord storage settlement = _settlements[settlementId];
        if (settlement.holder != msg.sender && settlement.writer != msg.sender) {
            revert Errors.Unauthorized();
        }
        
        settlement.status = SettlementStatus.DISPUTED;
        emit SettlementDisputed(settlementId, msg.sender, reason);
    }
    
    function resolveDispute(uint256 settlementId, bool inFavorOfHolder) external override onlyRole(DISPUTE_RESOLVER_ROLE) {
        SettlementRecord storage settlement = _settlements[settlementId];
        if (settlement.status != SettlementStatus.DISPUTED) revert Errors.SettlementNotFound();
        
        settlement.status = SettlementStatus.COMPLETED;
        // Additional resolution logic
    }
    
    // ============ Admin ============
    
    function setExerciseWindow(uint256 window) external onlyRole(ADMIN_ROLE) {
        exerciseWindow = window;
    }
    
    function setSettlementDelay(uint256 delay) external onlyRole(ADMIN_ROLE) {
        settlementDelay = delay;
    }
    
    function setAutoExercise(bool enabled, uint256 threshold) external onlyRole(ADMIN_ROLE) {
        autoExerciseEnabled = enabled;
        autoExerciseThreshold = threshold;
    }
    
    function registerWriter(uint256 optionId, address writer, uint256 quantity) external onlyRole(SETTLER_ROLE) {
        if (_writerPositions[optionId][writer] == 0) {
            _assignmentQueue[optionId].push(writer);
        }
        _writerPositions[optionId][writer] += quantity;
    }
    
    function pause() external onlyRole(ADMIN_ROLE) { _pause(); }
    function unpause() external onlyRole(ADMIN_ROLE) { _unpause(); }
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
