// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/**
 * @title OptionsGovernance
 * @notice Governance and access control for the options trading system
 */
contract OptionsGovernance is 
    Initializable,
    AccessControlUpgradeable,
    UUPSUpgradeable 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    bytes32 public constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 public constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    
    enum ProposalState { Pending, Active, Canceled, Defeated, Succeeded, Queued, Expired, Executed }
    
    struct Proposal {
        uint256 id;
        address proposer;
        address[] targets;
        uint256[] values;
        bytes[] calldatas;
        string description;
        uint256 startTime;
        uint256 endTime;
        uint256 forVotes;
        uint256 againstVotes;
        bool executed;
        bool canceled;
        mapping(address => bool) hasVoted;
    }
    
    struct SystemConfig {
        address priceOracle;
        address volatilityOracle;
        address tokenRegistry;
        address collateralManager;
        address optionsEngine;
        address orderBook;
        address liquidityPool;
        address settlementEngine;
        address riskManager;
    }
    
    // Proposals
    mapping(uint256 => Proposal) private _proposals;
    uint256 private _proposalCount;
    
    // System configuration
    SystemConfig public systemConfig;
    
    // Governance parameters
    uint256 public votingDelay;      // Time before voting starts
    uint256 public votingPeriod;     // Duration of voting
    uint256 public proposalThreshold; // Min votes to create proposal
    uint256 public quorumVotes;      // Min votes for quorum
    uint256 public timelockDelay;    // Delay before execution
    
    // Emergency controls
    bool public emergencyMode;
    mapping(address => bool) public emergencyAdmins;
    
    // Fee configuration
    uint256 public protocolFeeRate;  // Basis points
    address public feeCollector;
    
    // Authorized operators per contract
    mapping(address => mapping(address => bool)) public authorizedOperators;
    
    event ProposalCreated(uint256 indexed proposalId, address indexed proposer, string description);
    event ProposalExecuted(uint256 indexed proposalId);
    event ProposalCanceled(uint256 indexed proposalId);
    event VoteCast(address indexed voter, uint256 indexed proposalId, bool support, uint256 votes);
    event SystemConfigUpdated(string indexed component, address newAddress);
    event EmergencyModeActivated(address indexed activator);
    event EmergencyModeDeactivated(address indexed deactivator);
    event OperatorAuthorized(address indexed contract_, address indexed operator);
    event OperatorRevoked(address indexed contract_, address indexed operator);
    
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() { _disableInitializers(); }
    
    function initialize(address admin) external initializer {
        __AccessControl_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        _grantRole(PROPOSER_ROLE, admin);
        _grantRole(EXECUTOR_ROLE, admin);
        
        emergencyAdmins[admin] = true;
        feeCollector = admin;
        
        votingDelay = 1 days;
        votingPeriod = 3 days;
        proposalThreshold = 0;
        quorumVotes = 0;
        timelockDelay = 2 days;
        protocolFeeRate = 10; // 0.1%
    }
    
    // ============ System Configuration ============
    
    function setSystemConfig(
        address priceOracle,
        address volatilityOracle,
        address tokenRegistry,
        address collateralManager,
        address optionsEngine,
        address orderBook,
        address liquidityPool,
        address settlementEngine,
        address riskManager
    ) external onlyRole(ADMIN_ROLE) {
        systemConfig = SystemConfig({
            priceOracle: priceOracle,
            volatilityOracle: volatilityOracle,
            tokenRegistry: tokenRegistry,
            collateralManager: collateralManager,
            optionsEngine: optionsEngine,
            orderBook: orderBook,
            liquidityPool: liquidityPool,
            settlementEngine: settlementEngine,
            riskManager: riskManager
        });
    }
    
    function updateComponent(string calldata component, address newAddress) external onlyRole(ADMIN_ROLE) {
        bytes32 componentHash = keccak256(bytes(component));
        
        if (componentHash == keccak256("priceOracle")) systemConfig.priceOracle = newAddress;
        else if (componentHash == keccak256("volatilityOracle")) systemConfig.volatilityOracle = newAddress;
        else if (componentHash == keccak256("tokenRegistry")) systemConfig.tokenRegistry = newAddress;
        else if (componentHash == keccak256("collateralManager")) systemConfig.collateralManager = newAddress;
        else if (componentHash == keccak256("optionsEngine")) systemConfig.optionsEngine = newAddress;
        else if (componentHash == keccak256("orderBook")) systemConfig.orderBook = newAddress;
        else if (componentHash == keccak256("liquidityPool")) systemConfig.liquidityPool = newAddress;
        else if (componentHash == keccak256("settlementEngine")) systemConfig.settlementEngine = newAddress;
        else if (componentHash == keccak256("riskManager")) systemConfig.riskManager = newAddress;
        else revert("Invalid component");
        
        emit SystemConfigUpdated(component, newAddress);
    }
    
    function getSystemConfig() external view returns (SystemConfig memory) {
        return systemConfig;
    }
    
    // ============ Operator Management ============
    
    function authorizeOperator(address contract_, address operator) external onlyRole(ADMIN_ROLE) {
        authorizedOperators[contract_][operator] = true;
        emit OperatorAuthorized(contract_, operator);
    }
    
    function revokeOperator(address contract_, address operator) external onlyRole(ADMIN_ROLE) {
        authorizedOperators[contract_][operator] = false;
        emit OperatorRevoked(contract_, operator);
    }
    
    function isAuthorizedOperator(address contract_, address operator) external view returns (bool) {
        return authorizedOperators[contract_][operator];
    }
    
    // ============ Governance ============
    
    function propose(
        address[] calldata targets,
        uint256[] calldata values,
        bytes[] calldata calldatas,
        string calldata description
    ) external onlyRole(PROPOSER_ROLE) returns (uint256 proposalId) {
        require(targets.length == values.length && values.length == calldatas.length, "Invalid proposal");
        
        proposalId = ++_proposalCount;
        
        Proposal storage proposal = _proposals[proposalId];
        proposal.id = proposalId;
        proposal.proposer = msg.sender;
        proposal.targets = targets;
        proposal.values = values;
        proposal.calldatas = calldatas;
        proposal.description = description;
        proposal.startTime = block.timestamp + votingDelay;
        proposal.endTime = proposal.startTime + votingPeriod;
        
        emit ProposalCreated(proposalId, msg.sender, description);
    }
    
    function castVote(uint256 proposalId, bool support) external {
        Proposal storage proposal = _proposals[proposalId];
        require(block.timestamp >= proposal.startTime, "Voting not started");
        require(block.timestamp <= proposal.endTime, "Voting ended");
        require(!proposal.hasVoted[msg.sender], "Already voted");
        
        proposal.hasVoted[msg.sender] = true;
        
        uint256 votes = 1; // In production, this would be based on governance token balance
        
        if (support) {
            proposal.forVotes += votes;
        } else {
            proposal.againstVotes += votes;
        }
        
        emit VoteCast(msg.sender, proposalId, support, votes);
    }
    
    function execute(uint256 proposalId) external onlyRole(EXECUTOR_ROLE) {
        Proposal storage proposal = _proposals[proposalId];
        require(block.timestamp > proposal.endTime + timelockDelay, "Timelock not elapsed");
        require(!proposal.executed, "Already executed");
        require(!proposal.canceled, "Proposal canceled");
        require(proposal.forVotes > proposal.againstVotes, "Proposal defeated");
        
        proposal.executed = true;
        
        for (uint256 i = 0; i < proposal.targets.length; i++) {
            (bool success,) = proposal.targets[i].call{value: proposal.values[i]}(proposal.calldatas[i]);
            require(success, "Execution failed");
        }
        
        emit ProposalExecuted(proposalId);
    }
    
    function cancel(uint256 proposalId) external {
        Proposal storage proposal = _proposals[proposalId];
        require(msg.sender == proposal.proposer || hasRole(ADMIN_ROLE, msg.sender), "Not authorized");
        require(!proposal.executed, "Already executed");
        
        proposal.canceled = true;
        emit ProposalCanceled(proposalId);
    }
    
    function getProposalState(uint256 proposalId) external view returns (ProposalState) {
        Proposal storage proposal = _proposals[proposalId];
        
        if (proposal.canceled) return ProposalState.Canceled;
        if (proposal.executed) return ProposalState.Executed;
        if (block.timestamp < proposal.startTime) return ProposalState.Pending;
        if (block.timestamp <= proposal.endTime) return ProposalState.Active;
        if (proposal.forVotes <= proposal.againstVotes) return ProposalState.Defeated;
        if (block.timestamp <= proposal.endTime + timelockDelay) return ProposalState.Queued;
        if (block.timestamp > proposal.endTime + timelockDelay + 7 days) return ProposalState.Expired;
        
        return ProposalState.Succeeded;
    }
    
    // ============ Emergency Controls ============
    
    function activateEmergencyMode() external {
        require(emergencyAdmins[msg.sender], "Not emergency admin");
        emergencyMode = true;
        emit EmergencyModeActivated(msg.sender);
    }
    
    function deactivateEmergencyMode() external onlyRole(ADMIN_ROLE) {
        emergencyMode = false;
        emit EmergencyModeDeactivated(msg.sender);
    }
    
    function addEmergencyAdmin(address admin) external onlyRole(ADMIN_ROLE) {
        emergencyAdmins[admin] = true;
    }
    
    function removeEmergencyAdmin(address admin) external onlyRole(ADMIN_ROLE) {
        emergencyAdmins[admin] = false;
    }
    
    function emergencyPause(address contract_) external {
        require(emergencyAdmins[msg.sender] || emergencyMode, "Not authorized");
        (bool success,) = contract_.call(abi.encodeWithSignature("pause()"));
        require(success, "Pause failed");
    }
    
    function emergencyUnpause(address contract_) external onlyRole(ADMIN_ROLE) {
        (bool success,) = contract_.call(abi.encodeWithSignature("unpause()"));
        require(success, "Unpause failed");
    }
    
    // ============ Fee Configuration ============
    
    function setProtocolFeeRate(uint256 rate) external onlyRole(ADMIN_ROLE) {
        require(rate <= 1000, "Fee too high"); // Max 10%
        protocolFeeRate = rate;
    }
    
    function setFeeCollector(address collector) external onlyRole(ADMIN_ROLE) {
        require(collector != address(0), "Invalid address");
        feeCollector = collector;
    }
    
    // ============ Governance Parameters ============
    
    function setVotingDelay(uint256 delay) external onlyRole(ADMIN_ROLE) {
        votingDelay = delay;
    }
    
    function setVotingPeriod(uint256 period) external onlyRole(ADMIN_ROLE) {
        votingPeriod = period;
    }
    
    function setTimelockDelay(uint256 delay) external onlyRole(ADMIN_ROLE) {
        timelockDelay = delay;
    }
    
    function setQuorumVotes(uint256 quorum) external onlyRole(ADMIN_ROLE) {
        quorumVotes = quorum;
    }
    
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
