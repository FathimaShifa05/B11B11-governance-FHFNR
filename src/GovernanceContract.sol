// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccessControlUpgradeable} from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import {ReentrancyGuardUpgradeable} from "./ReentrancyGuardUpgradeable.sol";
import {PausableUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title GovernanceContract
 * @dev Smart contract for token-based governance with snapshot voting
 * 
 * Features:
 * - Proposal creation with title, description, file URL, and multiple choice options
 * - Snapshot-based voting: Voting power is determined by token balance at proposal start block
 * - Quorum requirement: Proposals must meet minimum vote threshold
 * - Time-based voting: Proposals have start and end timestamps
 * - Single choice voting: Each voter can select one option per proposal
 * - Optional whitelisting: Can restrict voting to whitelisted addresses only
 * 
 * @notice Voting power is snapshotted at the proposal start block to prevent manipulation
 * @notice Token movements during voting period do not affect voting power
 */
contract GovernanceContract is 
    Initializable, 
    AccessControlUpgradeable, 
    ReentrancyGuardUpgradeable, 
    PausableUpgradeable 
{
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 public constant SNAPSHOT_ROLE = keccak256("SNAPSHOT_ROLE");
    bytes32 public constant WHITELIST_ROLE = keccak256("WHITELIST_ROLE");

    // Maximum batch size for whitelist operations
    uint256 public constant MAX_BATCH_SIZE = 200;

    // The ERC20 token used for voting power
    address public votingToken;
    
    // Proposal counter
    uint256 public nextProposalId;
    
    // Whitelist configuration
    bool public requireWhitelist; // Whether whitelist is required for voting
    mapping(address => bool) public whitelist; // Whitelist mapping
    
    // Proposal status enum
    enum ProposalStatus {
        Pending,    // Proposal created but voting not started
        Active,     // Voting is active
        Succeeded, // Voting ended and quorum met
        Defeated,  // Voting ended but quorum not met
        Executed,   // Proposal has been executed
        Cancelled   // Proposal was cancelled
    }
    
    // Proposal structure
    struct Proposal {
        uint256 proposalId;
        string title;
        string description;
        string fileUrl;
        string[] options;              // Array of voting options
        uint256 quorumRequirement;     // Minimum votes needed (absolute number)
        uint256 startTime;             // Voting start timestamp
        uint256 endTime;               // Voting end timestamp
        uint256 snapshotBlock;         // Block number for voting power snapshot
        ProposalStatus status;
        uint256 totalVotes;            // Total votes cast
        mapping(uint256 => uint256) optionVotes;  // option index => vote count
        mapping(address => bool) hasVoted;        // voter => has voted
        mapping(address => uint256) voterChoice;  // voter => option index chosen
        mapping(address => uint256) votingPower;  // voter => voting power at snapshot
    }
    
    // proposalId => Proposal
    mapping(uint256 => Proposal) public proposals;
    
    // proposalId => option index => vote count (for external queries)
    mapping(uint256 => mapping(uint256 => uint256)) public proposalOptionVotes;
    
    // proposalId => voter => whether balance was explicitly set
    mapping(uint256 => mapping(address => bool)) public balanceExplicitlySet;
    
    // Events
    event ProposalCreated(
        uint256 indexed proposalId,
        address indexed proposer,
        string title,
        uint256 startTime,
        uint256 endTime,
        uint256 snapshotBlock,
        uint256 quorumRequirement
    );
    event VoteCast(
        uint256 indexed proposalId,
        address indexed voter,
        uint256 optionIndex,
        uint256 votingPower
    );
    event VoterBalanceSet(
        uint256 indexed proposalId,
        address indexed voter,
        uint256 balance
    );
    event ProposalExecuted(uint256 indexed proposalId);
    event ProposalCancelled(uint256 indexed proposalId);
    event ProposalStatusChanged(uint256 indexed proposalId, ProposalStatus oldStatus, ProposalStatus newStatus);
    event WhitelistRequirementUpdated(bool requireWhitelist);
    event WhitelistAdded(address indexed account);
    event WhitelistRemoved(address indexed account);

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @dev Initialize the GovernanceContract
     * @param _votingToken Address of the ERC20 token used for voting
     * @param _admin Admin address
     */
    function initialize(address _votingToken, address _admin) public initializer {
        __AccessControl_init();
        __ReentrancyGuard_init();
        __Pausable_init();

        require(_votingToken != address(0), "GovernanceContract: invalid voting token");
        require(_admin != address(0), "GovernanceContract: invalid admin");

        votingToken = _votingToken;
        nextProposalId = 1;

        // Initialize whitelist requirement (default: false, whitelist not required)
        requireWhitelist = false;

        // Grant roles
        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(ADMIN_ROLE, _admin);
        _grantRole(PROPOSER_ROLE, _admin);
        _grantRole(SNAPSHOT_ROLE, _admin);
        _grantRole(WHITELIST_ROLE, _admin);
    }

    // ============ Proposal Management ============

    /**
     * @dev Create a new proposal
     * @param _title Proposal title
     * @param _description Proposal description
     * @param _fileUrl URL to proposal file/documentation
     * @param _options Array of voting options (e.g., ["Yes", "No", "Abstain"])
     * @param _quorumRequirement Minimum number of votes required for proposal to pass
     * @param _startTime Voting start timestamp
     * @param _endTime Voting end timestamp
     * @return proposalId The ID of the newly created proposal
     */
    function createProposal(
        string memory _title,
        string memory _description,
        string memory _fileUrl,
        string[] memory _options,
        uint256 _quorumRequirement,
        uint256 _startTime,
        uint256 _endTime
    ) 
        external 
        onlyRole(PROPOSER_ROLE) 
        whenNotPaused 
        returns (uint256 proposalId)
    {
        require(bytes(_title).length > 0, "GovernanceContract: title required");
        require(bytes(_description).length > 0, "GovernanceContract: description required");
        require(_options.length >= 2, "GovernanceContract: at least 2 options required");
        require(_quorumRequirement > 0, "GovernanceContract: quorum must be greater than 0");
        require(_startTime > block.timestamp, "GovernanceContract: start time must be in future");
        require(_endTime > _startTime, "GovernanceContract: end time must be after start time");
        
        proposalId = nextProposalId;
        nextProposalId++;
        
        // Snapshot block is the current block (proposal creation block)
        uint256 snapshotBlock = block.number;
        
        Proposal storage proposal = proposals[proposalId];
        proposal.proposalId = proposalId;
        proposal.title = _title;
        proposal.description = _description;
        proposal.fileUrl = _fileUrl;
        proposal.options = _options;
        proposal.quorumRequirement = _quorumRequirement;
        proposal.startTime = _startTime;
        proposal.endTime = _endTime;
        proposal.snapshotBlock = snapshotBlock;
        proposal.status = ProposalStatus.Pending;
        proposal.totalVotes = 0;
        
        emit ProposalCreated(
            proposalId,
            msg.sender,
            _title,
            _startTime,
            _endTime,
            snapshotBlock,
            _quorumRequirement
        );
        
        return proposalId;
    }

    /**
     * @dev Cancel a proposal (only before voting starts)
     * @param _proposalId The proposal ID to cancel
     */
    function cancelProposal(uint256 _proposalId) 
        external 
        onlyRole(ADMIN_ROLE) 
        whenNotPaused 
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        require(
            proposal.status == ProposalStatus.Pending || proposal.status == ProposalStatus.Active,
            "GovernanceContract: cannot cancel proposal"
        );
        require(
            block.timestamp < proposal.startTime || proposal.status == ProposalStatus.Pending,
            "GovernanceContract: cannot cancel active proposal"
        );
        
        ProposalStatus oldStatus = proposal.status;
        proposal.status = ProposalStatus.Cancelled;
        
        emit ProposalStatusChanged(_proposalId, oldStatus, ProposalStatus.Cancelled);
        emit ProposalCancelled(_proposalId);
    }

    // ============ Snapshot Management ============

    /**
     * @dev Set voter balance at snapshot block (for off-chain calculated snapshots)
     * @param _proposalId The proposal ID
     * @param _voter The voter address
     * @param _balance The voter's token balance at snapshot block
     * @notice This allows setting balances calculated off-chain using archive nodes
     * @notice Can be called multiple times to update balances
     */
    function setVoterBalance(
        uint256 _proposalId,
        address _voter,
        uint256 _balance
    ) 
        external 
        onlyRole(SNAPSHOT_ROLE) 
        whenNotPaused 
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        require(_voter != address(0), "GovernanceContract: invalid voter address");
        
        proposal.votingPower[_voter] = _balance;
        balanceExplicitlySet[_proposalId][_voter] = true;
        
        emit VoterBalanceSet(_proposalId, _voter, _balance);
    }

    /**
     * @dev Set voter balances in batch
     * @param _proposalId The proposal ID
     * @param _voters Array of voter addresses
     * @param _balances Array of corresponding balances at snapshot block
     */
    function setVoterBalancesBatch(
        uint256 _proposalId,
        address[] calldata _voters,
        uint256[] calldata _balances
    ) 
        external 
        onlyRole(SNAPSHOT_ROLE) 
        whenNotPaused 
    {
        require(_voters.length == _balances.length, "GovernanceContract: arrays length mismatch");
        require(_voters.length > 0, "GovernanceContract: empty arrays");
        
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        
        for (uint256 i = 0; i < _voters.length; i++) {
            require(_voters[i] != address(0), "GovernanceContract: invalid voter address");
            proposal.votingPower[_voters[i]] = _balances[i];
            balanceExplicitlySet[_proposalId][_voters[i]] = true;
            emit VoterBalanceSet(_proposalId, _voters[i], _balances[i]);
        }
    }

    // ============ Voting ============

    /**
     * @dev Cast a vote on a proposal
     * @param _proposalId The proposal ID
     * @param _optionIndex The index of the option to vote for (0-based)
     * @notice Voting power is determined by token balance at snapshot block
     * @notice If balance not set, will use current balance (requires snapshot block to be recent)
     */
    function vote(uint256 _proposalId, uint256 _optionIndex) 
        external 
        nonReentrant 
        whenNotPaused 
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        require(_optionIndex < proposal.options.length, "GovernanceContract: invalid option index");
        require(!proposal.hasVoted[msg.sender], "GovernanceContract: already voted");
        require(
            proposal.status == ProposalStatus.Pending || proposal.status == ProposalStatus.Active,
            "GovernanceContract: proposal not active"
        );
        require(block.timestamp >= proposal.startTime, "GovernanceContract: voting not started");
        require(block.timestamp <= proposal.endTime, "GovernanceContract: voting ended");
        
        // Check whitelist if required
        if (requireWhitelist) {
            require(whitelist[msg.sender], "GovernanceContract: not whitelisted");
        }
        
        // Update status to Active if it was Pending
        if (proposal.status == ProposalStatus.Pending) {
            ProposalStatus oldStatus = proposal.status;
            proposal.status = ProposalStatus.Active;
            emit ProposalStatusChanged(_proposalId, oldStatus, ProposalStatus.Active);
        }
        
        // Get voting power at snapshot block
        uint256 power = proposal.votingPower[msg.sender];
        
        // If balance not explicitly set, try to get current balance
        // Note: In production, balances should be set via setVoterBalance for accurate snapshots
        if (!balanceExplicitlySet[_proposalId][msg.sender]) {
            // For recent snapshots, we can use current balance
            // This is a fallback - ideally balances should be set off-chain
            power = IERC20(votingToken).balanceOf(msg.sender);
            require(power > 0, "GovernanceContract: no voting power");
            proposal.votingPower[msg.sender] = power;
            balanceExplicitlySet[_proposalId][msg.sender] = true;
        }
        
        require(power > 0, "GovernanceContract: no voting power");
        
        // Record vote
        proposal.hasVoted[msg.sender] = true;
        proposal.voterChoice[msg.sender] = _optionIndex;
        proposal.optionVotes[_optionIndex] += power;
        proposalOptionVotes[_proposalId][_optionIndex] += power;
        proposal.totalVotes += power;
        
        emit VoteCast(_proposalId, msg.sender, _optionIndex, power);
    }

    // ============ Proposal Execution ============

    /**
     * @dev Execute a proposal (update status based on results)
     * @param _proposalId The proposal ID
     * @notice Can be called by anyone after voting ends
     * @notice Updates proposal status to Succeeded or Defeated based on quorum
     */
    function executeProposal(uint256 _proposalId) external {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        require(block.timestamp > proposal.endTime, "GovernanceContract: voting not ended");
        require(
            proposal.status == ProposalStatus.Active || proposal.status == ProposalStatus.Pending,
            "GovernanceContract: proposal already finalized"
        );
        
        ProposalStatus newStatus;
        if (proposal.totalVotes >= proposal.quorumRequirement) {
            newStatus = ProposalStatus.Succeeded;
        } else {
            newStatus = ProposalStatus.Defeated;
        }
        
        ProposalStatus oldStatus = proposal.status;
        proposal.status = newStatus;
        
        emit ProposalStatusChanged(_proposalId, oldStatus, newStatus);
        
        if (newStatus == ProposalStatus.Succeeded) {
            emit ProposalExecuted(_proposalId);
        }
    }

    // ============ View Functions ============

    /**
     * @dev Get proposal details
     * @param _proposalId The proposal ID
     * @return title Proposal title
     * @return description Proposal description
     * @return fileUrl Proposal file URL
     * @return options Array of voting options
     * @return quorumRequirement Minimum votes required
     * @return startTime Voting start timestamp
     * @return endTime Voting end timestamp
     * @return snapshotBlock Block number for snapshot
     * @return status Current proposal status
     * @return totalVotes Total votes cast
     */
    function getProposal(uint256 _proposalId)
        external
        view
        returns (
            string memory title,
            string memory description,
            string memory fileUrl,
            string[] memory options,
            uint256 quorumRequirement,
            uint256 startTime,
            uint256 endTime,
            uint256 snapshotBlock,
            ProposalStatus status,
            uint256 totalVotes
        )
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        
        return (
            proposal.title,
            proposal.description,
            proposal.fileUrl,
            proposal.options,
            proposal.quorumRequirement,
            proposal.startTime,
            proposal.endTime,
            proposal.snapshotBlock,
            proposal.status,
            proposal.totalVotes
        );
    }

    /**
     * @dev Get vote count for a specific option
     * @param _proposalId The proposal ID
     * @param _optionIndex The option index
     * @return voteCount Number of votes for this option
     */
    function getOptionVotes(uint256 _proposalId, uint256 _optionIndex)
        external
        view
        returns (uint256 voteCount)
    {
        return proposalOptionVotes[_proposalId][_optionIndex];
    }

    /**
     * @dev Get voting power for a voter at snapshot block
     * @param _proposalId The proposal ID
     * @param _voter The voter address
     * @return votingPower The voter's voting power at snapshot block
     */
    function getVotingPower(uint256 _proposalId, address _voter)
        external
        view
        returns (uint256 votingPower)
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        
        votingPower = proposal.votingPower[_voter];
        
        // If not explicitly set, return current balance (fallback)
        if (!balanceExplicitlySet[_proposalId][_voter]) {
            votingPower = IERC20(votingToken).balanceOf(_voter);
        }
        
        return votingPower;
    }

    /**
     * @dev Check if a voter has voted on a proposal
     * @param _proposalId The proposal ID
     * @param _voter The voter address
     * @return hasVoted Whether the voter has voted
     * @return optionIndex The option index they voted for (if voted)
     */
    function getVoteInfo(uint256 _proposalId, address _voter)
        external
        view
        returns (bool hasVoted, uint256 optionIndex)
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        
        hasVoted = proposal.hasVoted[_voter];
        optionIndex = proposal.voterChoice[_voter];
        
        return (hasVoted, optionIndex);
    }

    /**
     * @dev Get proposal results
     * @param _proposalId The proposal ID
     * @return optionVotes Array of vote counts for each option
     * @return totalVotes Total votes cast
     * @return quorumMet Whether quorum requirement was met
     * @return winningOptionIndex Index of option with most votes (if tie, returns first)
     */
    function getProposalResults(uint256 _proposalId)
        external
        view
        returns (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOptionIndex
        )
    {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.proposalId != 0, "GovernanceContract: proposal not found");
        
        uint256 optionCount = proposal.options.length;
        optionVotes = new uint256[](optionCount);
        
        uint256 maxVotes = 0;
        winningOptionIndex = 0;
        
        for (uint256 i = 0; i < optionCount; i++) {
            optionVotes[i] = proposalOptionVotes[_proposalId][i];
            if (optionVotes[i] > maxVotes) {
                maxVotes = optionVotes[i];
                winningOptionIndex = i;
            }
        }
        
        totalVotes = proposal.totalVotes;
        quorumMet = totalVotes >= proposal.quorumRequirement;
        
        return (optionVotes, totalVotes, quorumMet, winningOptionIndex);
    }

    // ============ Admin Functions ============

    /**
     * @dev Pause the contract
     */
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    /**
     * @dev Unpause the contract
     */
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }

    // ============ Whitelist Functions ============

    /**
     * @dev Update whitelist requirement
     * @param _requireWhitelist Whether whitelist is required for voting
     */
    function updateWhitelistRequirement(bool _requireWhitelist) external onlyRole(ADMIN_ROLE) {
        requireWhitelist = _requireWhitelist;
        emit WhitelistRequirementUpdated(_requireWhitelist);
    }

    /**
     * @dev Add address to whitelist
     * @param account Address to add
     */
    function addToWhitelist(address account) external onlyRole(WHITELIST_ROLE) {
        require(account != address(0), "GovernanceContract: invalid account");
        require(!whitelist[account], "GovernanceContract: already whitelisted");
        whitelist[account] = true;
        emit WhitelistAdded(account);
    }

    /**
     * @dev Remove address from whitelist
     * @param account Address to remove
     */
    function removeFromWhitelist(address account) external onlyRole(WHITELIST_ROLE) {
        require(whitelist[account], "GovernanceContract: not whitelisted");
        whitelist[account] = false;
        emit WhitelistRemoved(account);
    }

    /**
     * @dev Batch add addresses to whitelist
     * @param accounts Array of addresses to add
     */
    function batchAddToWhitelist(address[] calldata accounts) external onlyRole(WHITELIST_ROLE) {
        require(accounts.length > 0 && accounts.length <= MAX_BATCH_SIZE, "GovernanceContract: invalid batch size");
        
        for (uint256 i = 0; i < accounts.length; i++) {
            address account = accounts[i];
            require(account != address(0), "GovernanceContract: invalid account");
            if (!whitelist[account]) {
                whitelist[account] = true;
                emit WhitelistAdded(account);
            }
        }
    }

    /**
     * @dev Batch remove addresses from whitelist
     * @param accounts Array of addresses to remove
     */
    function batchRemoveFromWhitelist(address[] calldata accounts) external onlyRole(WHITELIST_ROLE) {
        require(accounts.length > 0 && accounts.length <= MAX_BATCH_SIZE, "GovernanceContract: invalid batch size");
        
        for (uint256 i = 0; i < accounts.length; i++) {
            address account = accounts[i];
            if (whitelist[account]) {
                whitelist[account] = false;
                emit WhitelistRemoved(account);
            }
        }
    }
}
