// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ISettlement
 * @notice Interface for options settlement engine
 */
interface ISettlement {
    
    enum SettlementStatus { PENDING, PROCESSING, COMPLETED, FAILED, DISPUTED }
    
    struct SettlementRecord {
        uint256 settlementId;
        uint256 optionId;
        uint256 positionId;
        address holder;
        address writer;
        uint256 quantity;
        uint256 settlementPrice;    // Price at settlement
        uint256 payoutAmount;
        address payoutToken;
        SettlementStatus status;
        uint256 settledAt;
        bytes32 settlementHash;
    }
    
    struct ExerciseRequest {
        uint256 requestId;
        uint256 positionId;
        address holder;
        uint256 quantity;
        uint256 requestedAt;
        bool isProcessed;
    }
    
    struct AssignmentRecord {
        uint256 assignmentId;
        uint256 optionId;
        address writer;
        uint256 quantity;
        uint256 settlementAmount;
        uint256 assignedAt;
    }
    
    struct ExpirationBatch {
        bytes32 batchId;
        uint256[] optionIds;
        uint256 expirationTime;
        uint256 settlementPrice;
        bool isProcessed;
        uint256 processedAt;
    }
    
    // Events
    event ExerciseRequested(
        uint256 indexed requestId,
        uint256 indexed positionId,
        address indexed holder,
        uint256 quantity
    );
    
    event OptionExercised(
        uint256 indexed settlementId,
        uint256 indexed optionId,
        address indexed holder,
        uint256 quantity,
        uint256 payoutAmount
    );
    
    event OptionAssigned(
        uint256 indexed assignmentId,
        uint256 indexed optionId,
        address indexed writer,
        uint256 quantity,
        uint256 settlementAmount
    );
    
    event ExpirationSettled(
        bytes32 indexed batchId,
        uint256[] optionIds,
        uint256 settlementPrice
    );
    
    event PhysicalDelivery(
        uint256 indexed settlementId,
        address indexed from,
        address indexed to,
        address token,
        uint256 amount
    );
    
    event SettlementDisputed(
        uint256 indexed settlementId,
        address indexed disputer,
        string reason
    );
    
    // Exercise functions
    function requestExercise(uint256 positionId, uint256 quantity) external returns (uint256 requestId);
    function processExercise(uint256 requestId) external returns (uint256 settlementId);
    function batchProcessExercises(uint256[] calldata requestIds) external;
    
    // Cash settlement
    function settleCash(
        uint256 optionId,
        uint256 positionId,
        uint256 quantity
    ) external returns (uint256 payoutAmount);
    
    // Physical settlement
    function settlePhysical(
        uint256 optionId,
        uint256 positionId,
        uint256 quantity
    ) external;
    
    function deliverUnderlying(uint256 settlementId) external;
    function receiveUnderlying(uint256 settlementId) external;
    
    // Expiration settlement
    function settleAtExpiration(uint256 optionId) external;
    function batchSettleExpiration(uint256[] calldata optionIds) external returns (bytes32 batchId);
    function getExpirationBatch(bytes32 batchId) external view returns (ExpirationBatch memory);
    
    // Assignment (for writers)
    function processAssignment(uint256 optionId, address writer, uint256 quantity) external;
    function getAssignmentQueue(uint256 optionId) external view returns (address[] memory writers, uint256[] memory quantities);
    
    // Queries
    function getSettlement(uint256 settlementId) external view returns (SettlementRecord memory);
    function getExerciseRequest(uint256 requestId) external view returns (ExerciseRequest memory);
    function getAssignment(uint256 assignmentId) external view returns (AssignmentRecord memory);
    function getPendingExercises(address holder) external view returns (ExerciseRequest[] memory);
    function getSettlementHistory(address account) external view returns (SettlementRecord[] memory);
    
    // Settlement price
    function getSettlementPrice(uint256 optionId) external view returns (uint256);
    function setSettlementPrice(uint256 optionId, uint256 price) external;
    
    // Dispute resolution
    function disputeSettlement(uint256 settlementId, string calldata reason) external;
    function resolveDispute(uint256 settlementId, bool inFavorOfHolder) external;
}
