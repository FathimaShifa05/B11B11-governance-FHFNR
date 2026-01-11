// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test, console} from "forge-std/Test.sol";
import {GovernanceContract} from "../src/GovernanceContract.sol";
import {Upgrades} from "@openzeppelin-foundry-upgrades/Upgrades.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

// Mock ERC20 token for testing
contract MockERC20 is ERC20 {
    constructor(string memory name, string memory symbol) ERC20(name, symbol) {
        _mint(msg.sender, 1000000 * 10 ** decimals());
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract GovernanceContractTest is Test {
    GovernanceContract public governance;
    MockERC20 public votingToken;
    
    address public admin;
    address public proposer;
    address public snapshotRole;
    address public whitelistRole;
    address public voter1;
    address public voter2;
    address public voter3;
    address public nonVoter;
    
    uint256 public constant INITIAL_BALANCE = 10000 * 10 ** 18;
    uint256 public proposalId;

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
    event ProposalStatusChanged(
        uint256 indexed proposalId,
        GovernanceContract.ProposalStatus oldStatus,
        GovernanceContract.ProposalStatus newStatus
    );
    event WhitelistRequirementUpdated(bool requireWhitelist);
    event WhitelistAdded(address indexed account);
    event WhitelistRemoved(address indexed account);

    function setUp() public {
        admin = address(this);
        proposer = address(0x100);
        snapshotRole = address(0x200);
        whitelistRole = address(0x300);
        voter1 = address(0x1);
        voter2 = address(0x2);
        voter3 = address(0x3);
        nonVoter = address(0x999);

        // Set block number and timestamp
        vm.roll(100);
        vm.warp(1000);

        // Deploy mock token
        votingToken = new MockERC20("Voting Token", "VOTE");

        // Deploy GovernanceContract with proxy
        address payable proxyAddress = payable(Upgrades.deployTransparentProxy(
            "GovernanceContract.sol",
            admin,
            abi.encodeCall(
                GovernanceContract.initialize,
                (address(votingToken), admin)
            )
        ));

        governance = GovernanceContract(proxyAddress);

        // Grant roles
        vm.prank(admin);
        governance.grantRole(governance.PROPOSER_ROLE(), proposer);
        vm.prank(admin);
        governance.grantRole(governance.SNAPSHOT_ROLE(), snapshotRole);
        vm.prank(admin);
        governance.grantRole(governance.WHITELIST_ROLE(), whitelistRole);

        // Distribute tokens
        votingToken.mint(voter1, INITIAL_BALANCE);
        votingToken.mint(voter2, INITIAL_BALANCE * 2);
        votingToken.mint(voter3, INITIAL_BALANCE / 2);
    }

    // ============ Initialization Tests ============

    function test_Initialization() public {
        assertEq(address(governance.votingToken()), address(votingToken));
        assertEq(governance.nextProposalId(), 1);
        assertTrue(governance.hasRole(governance.ADMIN_ROLE(), admin));
        assertTrue(governance.hasRole(governance.PROPOSER_ROLE(), admin));
        assertTrue(governance.hasRole(governance.SNAPSHOT_ROLE(), admin));
        assertTrue(governance.hasRole(governance.WHITELIST_ROLE(), admin));
        assertFalse(governance.requireWhitelist());
    }

    function test_Initialization_AllRolesGranted() public {
        assertTrue(governance.hasRole(governance.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(governance.hasRole(governance.ADMIN_ROLE(), admin));
        assertTrue(governance.hasRole(governance.PROPOSER_ROLE(), admin));
        assertTrue(governance.hasRole(governance.SNAPSHOT_ROLE(), admin));
        assertTrue(governance.hasRole(governance.WHITELIST_ROLE(), admin));
    }

    // ============ Proposal Creation Tests ============

    function test_CreateProposal() public {
        string[] memory options = new string[](3);
        options[0] = "Yes";
        options[1] = "No";
        options[2] = "Abstain";

        uint256 startTime = block.timestamp + 1 days;
        uint256 endTime = block.timestamp + 7 days;
        uint256 quorum = 1000 * 10 ** 18;

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Test Proposal",
            "This is a test proposal",
            "https://example.com/proposal.pdf",
            options,
            quorum,
            startTime,
            endTime
        );

        assertEq(id, 1);
        assertEq(governance.nextProposalId(), 2);

        (
            string memory title,
            ,
            ,
            ,
            uint256 quorumReq,
            uint256 start,
            uint256 end,
            uint256 snapshotBlock,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(id);

        assertEq(title, "Test Proposal");
        assertEq(quorumReq, quorum);
        assertEq(start, startTime);
        assertEq(end, endTime);
        assertEq(snapshotBlock, block.number);
        assertTrue(status == GovernanceContract.ProposalStatus.Pending);
    }

    function test_CreateProposal_InvalidTitle() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: title required");
        governance.createProposal(
            "",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_InvalidOptions() public {
        string[] memory options = new string[](1);
        options[0] = "Yes";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: at least 2 options required");
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_InvalidTime() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: start time must be in future");
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp - 1,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_InvalidEndTime() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: end time must be after start time");
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 7 days,
            block.timestamp + 1 days
        );
    }

    function test_CreateProposal_InvalidQuorum() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: quorum must be greater than 0");
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            0,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_InvalidDescription() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: description required");
        governance.createProposal(
            "Title",
            "",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_Unauthorized() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(voter1);
        vm.expectRevert();
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_WhenPaused() public {
        vm.prank(admin);
        governance.pause();

        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        vm.expectRevert();
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_CreateProposal_EventEmitted() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        uint256 startTime = block.timestamp + 1 days;
        uint256 endTime = block.timestamp + 7 days;
        uint256 quorum = 1000 * 10 ** 18;

        vm.prank(proposer);
        vm.expectEmit(true, true, false, true);
        emit ProposalCreated(1, proposer, "Test Proposal", startTime, endTime, block.number, quorum);
        governance.createProposal(
            "Test Proposal",
            "Description",
            "https://example.com",
            options,
            quorum,
            startTime,
            endTime
        );
    }

    function test_CreateMultipleProposals() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        uint256 id1 = governance.createProposal(
            "Proposal 1",
            "Description 1",
            "https://example.com/1",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        vm.prank(proposer);
        uint256 id2 = governance.createProposal(
            "Proposal 2",
            "Description 2",
            "https://example.com/2",
            options,
            2000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        assertEq(id1, 1);
        assertEq(id2, 2);
        assertEq(governance.nextProposalId(), 3);
    }

    // ============ Snapshot Tests ============

    function test_SetVoterBalance() public {
        _createProposal();
        
        uint256 balance1 = INITIAL_BALANCE;
        uint256 balance2 = INITIAL_BALANCE * 2;

        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, balance1);

        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter2, balance2);

        assertEq(governance.getVotingPower(proposalId, voter1), balance1);
        assertEq(governance.getVotingPower(proposalId, voter2), balance2);
    }

    function test_SetVoterBalancesBatch() public {
        _createProposal();
        
        address[] memory voters = new address[](3);
        uint256[] memory balances = new uint256[](3);
        
        voters[0] = voter1;
        voters[1] = voter2;
        voters[2] = voter3;
        
        balances[0] = INITIAL_BALANCE;
        balances[1] = INITIAL_BALANCE * 2;
        balances[2] = INITIAL_BALANCE / 2;

        vm.prank(snapshotRole);
        governance.setVoterBalancesBatch(proposalId, voters, balances);

        assertEq(governance.getVotingPower(proposalId, voter1), INITIAL_BALANCE);
        assertEq(governance.getVotingPower(proposalId, voter2), INITIAL_BALANCE * 2);
        assertEq(governance.getVotingPower(proposalId, voter3), INITIAL_BALANCE / 2);
    }

    function test_SetVoterBalance_InvalidProposal() public {
        vm.prank(snapshotRole);
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.setVoterBalance(999, voter1, INITIAL_BALANCE);
    }

    function test_SetVoterBalance_InvalidVoter() public {
        _createProposal();
        
        vm.prank(snapshotRole);
        vm.expectRevert("GovernanceContract: invalid voter address");
        governance.setVoterBalance(proposalId, address(0), INITIAL_BALANCE);
    }

    function test_SetVoterBalance_Unauthorized() public {
        _createProposal();
        
        vm.prank(voter1);
        vm.expectRevert();
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
    }

    function test_SetVoterBalancesBatch_ArrayMismatch() public {
        _createProposal();
        
        address[] memory voters = new address[](2);
        uint256[] memory balances = new uint256[](3);
        
        voters[0] = voter1;
        voters[1] = voter2;
        
        balances[0] = INITIAL_BALANCE;
        balances[1] = INITIAL_BALANCE * 2;
        balances[2] = INITIAL_BALANCE / 2;

        vm.prank(snapshotRole);
        vm.expectRevert("GovernanceContract: arrays length mismatch");
        governance.setVoterBalancesBatch(proposalId, voters, balances);
    }

    function test_SetVoterBalancesBatch_EmptyArrays() public {
        _createProposal();
        
        address[] memory voters = new address[](0);
        uint256[] memory balances = new uint256[](0);

        vm.prank(snapshotRole);
        vm.expectRevert("GovernanceContract: empty arrays");
        governance.setVoterBalancesBatch(proposalId, voters, balances);
    }

    function test_SetVoterBalance_EventEmitted() public {
        _createProposal();
        
        vm.prank(snapshotRole);
        vm.expectEmit(true, true, false, true);
        emit VoterBalanceSet(proposalId, voter1, INITIAL_BALANCE);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
    }

    function test_SetVoterBalance_UpdateExisting() public {
        _createProposal();
        
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
        assertEq(governance.getVotingPower(proposalId, voter1), INITIAL_BALANCE);

        // Update balance
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE * 2);
        assertEq(governance.getVotingPower(proposalId, voter1), INITIAL_BALANCE * 2);
    }

    // ============ Voting Tests ============

    function test_Vote_WithSnapshot() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        uint256 power1 = governance.getVotingPower(proposalId, voter1);
        
        vm.prank(voter1);
        governance.vote(proposalId, 0); // Vote for option 0

        (bool hasVoted, uint256 choice) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
        assertEq(choice, 0);
        assertEq(governance.getOptionVotes(proposalId, 0), power1);
    }

    function test_Vote_WithoutSnapshot_UsesCurrentBalance() public {
        _createProposal();
        _startVoting();

        // Vote without setting snapshot balance - should use current balance
        uint256 currentBalance = votingToken.balanceOf(voter1);
        
        vm.prank(voter1);
        governance.vote(proposalId, 1); // Vote for option 1

        assertEq(governance.getOptionVotes(proposalId, 1), currentBalance);
    }

    function test_Vote_MultipleVoters() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(voter1);
        governance.vote(proposalId, 0); // Yes

        vm.prank(voter2);
        governance.vote(proposalId, 0); // Yes

        vm.prank(voter3);
        governance.vote(proposalId, 1); // No

        assertEq(governance.getOptionVotes(proposalId, 0), INITIAL_BALANCE * 3); // voter1 + voter2
        assertEq(governance.getOptionVotes(proposalId, 1), INITIAL_BALANCE / 2); // voter3
    }

    function test_Vote_AlreadyVoted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(voter1);
        governance.vote(proposalId, 0);

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: already voted");
        governance.vote(proposalId, 1);
    }

    function test_Vote_InvalidOption() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: invalid option index");
        governance.vote(proposalId, 10); // Invalid option
    }

    function test_Vote_BeforeStart() public {
        _createProposal();
        _setVoterBalances();

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: voting not started");
        governance.vote(proposalId, 0);
    }

    function test_Vote_AfterEnd() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        _endVoting();

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: voting ended");
        governance.vote(proposalId, 0);
    }

    function test_Vote_NoVotingPower() public {
        _createProposal();
        _startVoting();

        vm.prank(nonVoter);
        vm.expectRevert("GovernanceContract: no voting power");
        governance.vote(proposalId, 0);
    }

    function test_Vote_TokenTransferDuringVoting() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Transfer tokens after voting started
        vm.prank(voter1);
        votingToken.transfer(voter2, 1000 * 10 ** 18);

        // Voting power should still be based on snapshot
        uint256 power1 = governance.getVotingPower(proposalId, voter1);
        assertEq(power1, INITIAL_BALANCE); // Should be snapshot balance, not current

        vm.prank(voter1);
        governance.vote(proposalId, 0);

        // Vote should use snapshot balance, not current balance
        assertEq(governance.getOptionVotes(proposalId, 0), INITIAL_BALANCE);
    }

    function test_Vote_InvalidProposal() public {
        _startVoting();
        
        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.vote(999, 0);
    }

    function test_Vote_OnCancelledProposal() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(admin);
        governance.cancelProposal(proposalId);

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: proposal not active");
        governance.vote(proposalId, 0);
    }

    function test_Vote_OnExecutedProposal() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();
        governance.executeProposal(proposalId);

        vm.prank(voter3);
        vm.expectRevert("GovernanceContract: proposal not active");
        governance.vote(proposalId, 0);
    }

    function test_Vote_StatusTransitionToActive() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // First vote should transition from Pending to Active
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Active);
    }

    function test_Vote_EventEmitted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        uint256 power = governance.getVotingPower(proposalId, voter1);
        
        vm.prank(voter1);
        vm.expectEmit(true, true, false, true);
        emit VoteCast(proposalId, voter1, 0, power);
        governance.vote(proposalId, 0);
    }

    function test_Vote_AllOptions() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote for each option
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 1);
        vm.prank(voter3);
        governance.vote(proposalId, 2);

        assertEq(governance.getOptionVotes(proposalId, 0), INITIAL_BALANCE);
        assertEq(governance.getOptionVotes(proposalId, 1), INITIAL_BALANCE * 2);
        assertEq(governance.getOptionVotes(proposalId, 2), INITIAL_BALANCE / 2);
    }

    function test_Vote_ZeroVotingPowerAfterSnapshot() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Set balance to 0 after snapshot
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, 0);

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: no voting power");
        governance.vote(proposalId, 0);
    }

    // ============ Proposal Execution Tests ============

    function test_ExecuteProposal_Succeeded() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        // Vote enough to meet quorum
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();

        governance.executeProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Succeeded);
    }

    function test_ExecuteProposal_Defeated() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        // Vote but not enough to meet quorum
        vm.prank(voter3);
        governance.vote(proposalId, 0); // Only voter3 votes, not enough

        _endVoting();

        governance.executeProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Defeated);
    }

    function test_ExecuteProposal_BeforeEnd() public {
        _createProposal();
        _startVoting();

        vm.expectRevert("GovernanceContract: voting not ended");
        governance.executeProposal(proposalId);
    }

    function test_ExecuteProposal_InvalidProposal() public {
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.executeProposal(999);
    }

    function test_ExecuteProposal_AlreadyExecuted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();
        governance.executeProposal(proposalId);

        vm.expectRevert("GovernanceContract: proposal already finalized");
        governance.executeProposal(proposalId);
    }

    function test_ExecuteProposal_OnCancelledProposal() public {
        _createProposal();
        _startVoting();
        _endVoting();

        vm.prank(admin);
        governance.cancelProposal(proposalId);

        vm.expectRevert("GovernanceContract: proposal already finalized");
        governance.executeProposal(proposalId);
    }

    function test_ExecuteProposal_EventEmitted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();

        vm.expectEmit(true, false, false, false);
        emit ProposalExecuted(proposalId);
        governance.executeProposal(proposalId);
    }

    function test_ExecuteProposal_StatusChangeEvent() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();

        vm.expectEmit(true, false, false, true);
        emit ProposalStatusChanged(proposalId, GovernanceContract.ProposalStatus.Active, GovernanceContract.ProposalStatus.Succeeded);
        governance.executeProposal(proposalId);
    }

    // ============ Proposal Cancellation Tests ============

    function test_CancelProposal() public {
        _createProposal();

        vm.prank(admin);
        governance.cancelProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Cancelled);
    }

    function test_CancelProposal_NotPending() public {
        _createProposal();
        _startVoting();
        _endVoting();
        governance.executeProposal(proposalId);

        vm.prank(admin);
        vm.expectRevert("GovernanceContract: cannot cancel proposal");
        governance.cancelProposal(proposalId);
    }

    function test_CancelProposal_InvalidProposal() public {
        vm.prank(admin);
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.cancelProposal(999);
    }

    function test_CancelProposal_Unauthorized() public {
        _createProposal();

        vm.prank(voter1);
        vm.expectRevert();
        governance.cancelProposal(proposalId);
    }

    // ============ View Function Tests ============

    function test_GetProposalResults() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);
        vm.prank(voter3);
        governance.vote(proposalId, 1);

        (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        assertEq(optionVotes[0], INITIAL_BALANCE * 3); // voter1 + voter2
        assertEq(optionVotes[1], INITIAL_BALANCE / 2); // voter3
        assertEq(totalVotes, INITIAL_BALANCE * 3 + INITIAL_BALANCE / 2);
        assertTrue(quorumMet);
        assertEq(winningOption, 0);
    }

    function test_GetProposalResults_InvalidProposal() public {
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.getProposalResults(999);
    }

    function test_GetProposalResults_NoVotes() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        assertEq(optionVotes.length, 3);
        assertEq(optionVotes[0], 0);
        assertEq(optionVotes[1], 0);
        assertEq(optionVotes[2], 0);
        assertEq(totalVotes, 0);
        assertFalse(quorumMet);
        assertEq(winningOption, 0); // First option wins in case of tie
    }

    function test_GetProposalResults_Tie() public {
        _createProposal();
        _startVoting();

        // Set same balance for both voters to create a tie
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter2, INITIAL_BALANCE);

        // Create a tie between option 0 and 1
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 1);

        (
            uint256[] memory optionVotes,
            ,
            ,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        // In case of tie, first option with max votes wins
        assertEq(winningOption, 0);
    }

    function test_GetProposal_InvalidProposal() public {
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.getProposal(999);
    }

    function test_GetProposal_AllFields() public {
        _createProposal();

        (
            string memory title,
            string memory description,
            string memory fileUrl,
            string[] memory options,
            uint256 quorumReq,
            uint256 start,
            uint256 end,
            uint256 snapshotBlock,
            GovernanceContract.ProposalStatus status,
            uint256 totalVotes
        ) = governance.getProposal(proposalId);

        assertEq(title, "Test Proposal");
        assertEq(keccak256(bytes(description)), keccak256(bytes("This is a test proposal")));
        assertEq(fileUrl, "https://example.com/proposal.pdf");
        assertEq(options.length, 3);
        assertEq(options[0], "Yes");
        assertEq(options[1], "No");
        assertEq(options[2], "Abstain");
        assertEq(quorumReq, INITIAL_BALANCE * 2);
        assertTrue(start > block.timestamp);
        assertTrue(end > start);
        assertEq(snapshotBlock, block.number);
        assertTrue(status == GovernanceContract.ProposalStatus.Pending);
        assertEq(totalVotes, 0);
    }

    function test_GetVotingPower_InvalidProposal() public {
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.getVotingPower(999, voter1);
    }

    function test_GetVotingPower_NotSet() public {
        _createProposal();
        
        // Should return current balance if not set
        uint256 currentBalance = votingToken.balanceOf(voter1);
        uint256 power = governance.getVotingPower(proposalId, voter1);
        assertEq(power, currentBalance);
    }

    function test_GetVoteInfo_InvalidProposal() public {
        vm.expectRevert("GovernanceContract: proposal not found");
        governance.getVoteInfo(999, voter1);
    }

    function test_GetVoteInfo_NotVoted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        (bool hasVoted, uint256 choice) = governance.getVoteInfo(proposalId, voter1);
        assertFalse(hasVoted);
        assertEq(choice, 0);
    }

    function test_GetOptionVotes_InvalidOption() public {
        _createProposal();
        
        // Should return 0 for invalid option index
        uint256 votes = governance.getOptionVotes(proposalId, 999);
        assertEq(votes, 0);
    }

    // ============ Admin Functions Tests ============

    function test_Pause() public {
        vm.prank(admin);
        governance.pause();
        assertTrue(governance.paused());
    }

    function test_Unpause() public {
        vm.prank(admin);
        governance.pause();
        vm.prank(admin);
        governance.unpause();
        assertFalse(governance.paused());
    }

    function test_Pause_Unauthorized() public {
        vm.prank(voter1);
        vm.expectRevert();
        governance.pause();
    }

    function test_Unpause_Unauthorized() public {
        vm.prank(admin);
        governance.pause();

        vm.prank(voter1);
        vm.expectRevert();
        governance.unpause();
    }

    function test_Vote_WhenPaused() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        vm.prank(admin);
        governance.pause();

        vm.prank(voter1);
        vm.expectRevert();
        governance.vote(proposalId, 0);
    }

    function test_SetVoterBalance_WhenPaused() public {
        _createProposal();
        
        vm.prank(admin);
        governance.pause();

        vm.prank(snapshotRole);
        vm.expectRevert();
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
    }

    function test_ExecuteProposal_WhenPaused() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();

        vm.prank(admin);
        governance.pause();

        // Execute should still work when paused (view-like operation)
        governance.executeProposal(proposalId);
    }

    // ============ Whitelist Tests ============

    function test_Initialization_WhitelistDisabled() public {
        assertFalse(governance.requireWhitelist());
    }

    function test_UpdateWhitelistRequirement() public {
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);
        assertTrue(governance.requireWhitelist());

        vm.prank(admin);
        governance.updateWhitelistRequirement(false);
        assertFalse(governance.requireWhitelist());
    }

    function test_AddToWhitelist() public {
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        assertTrue(governance.whitelist(voter1));
    }

    function test_RemoveFromWhitelist() public {
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        assertTrue(governance.whitelist(voter1));

        vm.prank(whitelistRole);
        governance.removeFromWhitelist(voter1);
        assertFalse(governance.whitelist(voter1));
    }

    function test_BatchAddToWhitelist() public {
        address[] memory accounts = new address[](3);
        accounts[0] = voter1;
        accounts[1] = voter2;
        accounts[2] = voter3;

        vm.prank(whitelistRole);
        governance.batchAddToWhitelist(accounts);

        assertTrue(governance.whitelist(voter1));
        assertTrue(governance.whitelist(voter2));
        assertTrue(governance.whitelist(voter3));
    }

    function test_BatchRemoveFromWhitelist() public {
        address[] memory accounts = new address[](3);
        accounts[0] = voter1;
        accounts[1] = voter2;
        accounts[2] = voter3;

        vm.prank(whitelistRole);
        governance.batchAddToWhitelist(accounts);

        vm.prank(whitelistRole);
        governance.batchRemoveFromWhitelist(accounts);

        assertFalse(governance.whitelist(voter1));
        assertFalse(governance.whitelist(voter2));
        assertFalse(governance.whitelist(voter3));
    }

    function test_Vote_WithWhitelist_Whitelisted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Enable whitelist
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);

        // Add voter to whitelist
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);

        // Should be able to vote
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (bool hasVoted, ) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
    }

    function test_Vote_WithWhitelist_NotWhitelisted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Enable whitelist
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);

        // Try to vote without being whitelisted
        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: not whitelisted");
        governance.vote(proposalId, 0);
    }

    function test_Vote_WithoutWhitelist_Works() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Whitelist not required, should work
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (bool hasVoted, ) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
    }

    function test_AddToWhitelist_InvalidAddress() public {
        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: invalid account");
        governance.addToWhitelist(address(0));
    }

    function test_AddToWhitelist_AlreadyWhitelisted() public {
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);

        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: already whitelisted");
        governance.addToWhitelist(voter1);
    }

    function test_RemoveFromWhitelist_NotWhitelisted() public {
        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: not whitelisted");
        governance.removeFromWhitelist(voter1);
    }

    function test_UpdateWhitelistRequirement_OnlyAdmin() public {
        vm.prank(voter1);
        vm.expectRevert();
        governance.updateWhitelistRequirement(true);
    }

    function test_AddToWhitelist_OnlyWhitelistRole() public {
        vm.prank(voter1);
        vm.expectRevert();
        governance.addToWhitelist(voter2);
    }

    function test_BatchAddToWhitelist_InvalidBatchSize() public {
        uint256 maxBatch = governance.MAX_BATCH_SIZE();
        address[] memory accounts = new address[](maxBatch + 1);
        for (uint256 i = 0; i < maxBatch + 1; i++) {
            accounts[i] = address(uint160(i + 100));
        }

        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: invalid batch size");
        governance.batchAddToWhitelist(accounts);
    }

    function test_BatchAddToWhitelist_EmptyArray() public {
        address[] memory accounts = new address[](0);

        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: invalid batch size");
        governance.batchAddToWhitelist(accounts);
    }

    function test_BatchAddToWhitelist_InvalidAddress() public {
        address[] memory accounts = new address[](1);
        accounts[0] = address(0);

        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: invalid account");
        governance.batchAddToWhitelist(accounts);
    }

    function test_BatchAddToWhitelist_AlreadyWhitelisted() public {
        address[] memory accounts = new address[](1);
        accounts[0] = voter1;

        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);

        // Should not revert, just skip if already whitelisted
        vm.prank(whitelistRole);
        governance.batchAddToWhitelist(accounts);
        
        assertTrue(governance.whitelist(voter1));
    }

    function test_BatchRemoveFromWhitelist_InvalidBatchSize() public {
        uint256 maxBatch = governance.MAX_BATCH_SIZE();
        address[] memory accounts = new address[](maxBatch + 1);
        for (uint256 i = 0; i < maxBatch + 1; i++) {
            accounts[i] = address(uint160(i + 100));
        }

        vm.prank(whitelistRole);
        vm.expectRevert("GovernanceContract: invalid batch size");
        governance.batchRemoveFromWhitelist(accounts);
    }

    function test_BatchRemoveFromWhitelist_NotWhitelisted() public {
        address[] memory accounts = new address[](1);
        accounts[0] = voter1;

        // Should not revert, just skip if not whitelisted
        vm.prank(whitelistRole);
        governance.batchRemoveFromWhitelist(accounts);
        
        assertFalse(governance.whitelist(voter1));
    }

    function test_Whitelist_EventEmitted() public {
        vm.prank(whitelistRole);
        vm.expectEmit(true, false, false, false);
        emit WhitelistAdded(voter1);
        governance.addToWhitelist(voter1);

        vm.prank(whitelistRole);
        vm.expectEmit(true, false, false, false);
        emit WhitelistRemoved(voter1);
        governance.removeFromWhitelist(voter1);
    }

    function test_UpdateWhitelistRequirement_EventEmitted() public {
        vm.prank(admin);
        vm.expectEmit(true, false, false, true);
        emit WhitelistRequirementUpdated(true);
        governance.updateWhitelistRequirement(true);
    }

    function test_Whitelist_ComplexScenario() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Enable whitelist
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);

        // Add voters to whitelist
        address[] memory voters = new address[](2);
        voters[0] = voter1;
        voters[1] = voter2;
        vm.prank(whitelistRole);
        governance.batchAddToWhitelist(voters);

        // Voter1 and voter2 can vote
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        // Remove voter1 from whitelist (but they already voted)
        vm.prank(whitelistRole);
        governance.removeFromWhitelist(voter1);

        // Voter3 cannot vote (not whitelisted)
        vm.prank(voter3);
        vm.expectRevert("GovernanceContract: not whitelisted");
        governance.vote(proposalId, 0);

        // Disable whitelist requirement
        vm.prank(admin);
        governance.updateWhitelistRequirement(false);

        // Now voter3 can vote
        vm.prank(voter3);
        governance.vote(proposalId, 1);
    }

    // ============ Integration Tests ============

    function test_FullProposalLifecycle() public {
        // Create proposal
        _createProposal();
        
        // Set voter balances
        _setVoterBalances();
        
        // Check initial state
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
            uint256 totalVotes
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Pending);
        assertEq(totalVotes, 0);
        
        // Start voting
        _startVoting();
        
        // Vote
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);
        
        // Check status changed to Active
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            status,
            totalVotes
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Active);
        assertEq(totalVotes, INITIAL_BALANCE * 3);
        
        // End voting
        _endVoting();
        
        // Execute proposal
        governance.executeProposal(proposalId);
        
        // Check final state
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            status,
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Succeeded);
    }

    function test_MultipleProposals_Independent() public {
        // Create first proposal
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        uint256 id1 = governance.createProposal(
            "Proposal 1",
            "Description 1",
            "https://example.com/1",
            options,
            INITIAL_BALANCE,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        // Create second proposal
        vm.prank(proposer);
        uint256 id2 = governance.createProposal(
            "Proposal 2",
            "Description 2",
            "https://example.com/2",
            options,
            INITIAL_BALANCE * 2,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        // Set balances for both
        vm.prank(snapshotRole);
        governance.setVoterBalance(id1, voter1, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(id2, voter1, INITIAL_BALANCE);

        // Start voting for both
        _startVoting();

        // Vote on first proposal
        vm.prank(voter1);
        governance.vote(id1, 0);

        // Vote on second proposal
        vm.prank(voter1);
        governance.vote(id2, 1);

        // Check both votes recorded
        (bool hasVoted1, uint256 choice1) = governance.getVoteInfo(id1, voter1);
        (bool hasVoted2, uint256 choice2) = governance.getVoteInfo(id2, voter1);

        assertTrue(hasVoted1);
        assertTrue(hasVoted2);
        assertEq(choice1, 0);
        assertEq(choice2, 1);
    }

    function test_Vote_StatusTransition() public {
        _createProposal();
        _setVoterBalances();

        // Check initial status
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Pending);

        _startVoting();

        // First vote transitions to Active
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            status,
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Active);
    }

    function test_GetProposalResults_AllScenarios() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // No votes
        (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);
        assertEq(optionVotes.length, 3);
        assertEq(totalVotes, 0);
        assertFalse(quorumMet);
        assertEq(winningOption, 0);

        // Add votes
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 1);

        (
            optionVotes,
            totalVotes,
            quorumMet,
            winningOption
        ) = governance.getProposalResults(proposalId);
        assertEq(optionVotes[0], INITIAL_BALANCE);
        assertEq(optionVotes[1], INITIAL_BALANCE * 2);
        assertEq(totalVotes, INITIAL_BALANCE * 3);
        assertTrue(quorumMet);
        assertEq(winningOption, 1); // voter2 has more voting power
    }

    function test_Whitelist_RemoveAfterVoting() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Enable whitelist
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);

        // Add and vote
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        // Remove from whitelist (should not affect already cast vote)
        vm.prank(whitelistRole);
        governance.removeFromWhitelist(voter1);

        // Vote is still recorded
        (bool hasVoted, ) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
    }

    function test_CancelProposal_AfterVotingStarted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote first (changes status to Active)
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        // Try to cancel active proposal (should fail based on contract logic)
        vm.prank(admin);
        // The contract checks: block.timestamp < proposal.startTime || proposal.status == ProposalStatus.Pending
        // Since voting has started and status is Active, cancellation should fail
        vm.expectRevert("GovernanceContract: cannot cancel active proposal");
        governance.cancelProposal(proposalId);
    }

    function test_ExecuteProposal_QuorumNotMet() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote but not enough for quorum
        vm.prank(voter3);
        governance.vote(proposalId, 0); // Only voter3, not enough

        _endVoting();

        governance.executeProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Defeated);
    }

    function test_GetVotingPower_AfterVoting() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        uint256 powerBefore = governance.getVotingPower(proposalId, voter1);
        assertEq(powerBefore, INITIAL_BALANCE);

        // Vote
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        // Power should remain the same
        uint256 powerAfter = governance.getVotingPower(proposalId, voter1);
        assertEq(powerAfter, INITIAL_BALANCE);
    }

    // ============ Edge Case Tests ============

    function test_BatchAddToWhitelist_ExactMaxBatchSize() public {
        uint256 maxBatch = governance.MAX_BATCH_SIZE();
        address[] memory accounts = new address[](maxBatch);
        for (uint256 i = 0; i < maxBatch; i++) {
            accounts[i] = address(uint160(i + 1000));
        }

        vm.prank(whitelistRole);
        governance.batchAddToWhitelist(accounts);

        // Verify all added
        for (uint256 i = 0; i < maxBatch; i++) {
            assertTrue(governance.whitelist(accounts[i]));
        }
    }

    function test_ExecuteProposal_QuorumExactlyMet() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote exactly to meet quorum (quorum is INITIAL_BALANCE * 2)
        vm.prank(voter1);
        governance.vote(proposalId, 0); // INITIAL_BALANCE
        vm.prank(voter2);
        governance.vote(proposalId, 0); // INITIAL_BALANCE * 2

        _endVoting();

        governance.executeProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Succeeded);
    }

    function test_ExecuteProposal_QuorumExactlyNotMet() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote just below quorum (quorum is INITIAL_BALANCE * 2)
        vm.prank(voter1);
        governance.vote(proposalId, 0); // INITIAL_BALANCE
        vm.prank(voter3);
        governance.vote(proposalId, 0); // INITIAL_BALANCE / 2
        // Total: INITIAL_BALANCE * 1.5 < INITIAL_BALANCE * 2

        _endVoting();

        governance.executeProposal(proposalId);

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
        ) = governance.getProposal(proposalId);

        assertTrue(status == GovernanceContract.ProposalStatus.Defeated);
    }

    function test_CreateProposal_ManyOptions() public {
        string[] memory options = new string[](10);
        for (uint256 i = 0; i < 10; i++) {
            options[i] = string(abi.encodePacked("Option ", vm.toString(i)));
        }

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Many Options Proposal",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        (
            ,
            ,
            ,
            string[] memory returnedOptions,
            ,
            ,
            ,
            ,
            ,
        ) = governance.getProposal(id);

        assertEq(returnedOptions.length, 10);
    }

    function test_Vote_AllOptionsInProposal() public {
        string[] memory options = new string[](5);
        for (uint256 i = 0; i < 5; i++) {
            options[i] = string(abi.encodePacked("Option ", vm.toString(i)));
        }

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Multi Option",
            "Description",
            "https://example.com",
            options,
            INITIAL_BALANCE,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        vm.prank(snapshotRole);
        governance.setVoterBalance(id, voter1, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(id, voter2, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(id, voter3, INITIAL_BALANCE);

        _startVoting();

        // Vote for each option
        vm.prank(voter1);
        governance.vote(id, 0);
        vm.prank(voter2);
        governance.vote(id, 1);
        vm.prank(voter3);
        governance.vote(id, 2);

        assertEq(governance.getOptionVotes(id, 0), INITIAL_BALANCE);
        assertEq(governance.getOptionVotes(id, 1), INITIAL_BALANCE);
        assertEq(governance.getOptionVotes(id, 2), INITIAL_BALANCE);
        assertEq(governance.getOptionVotes(id, 3), 0);
        assertEq(governance.getOptionVotes(id, 4), 0);
    }

    function test_SetVoterBalancesBatch_LargeBatch() public {
        _createProposal();
        
        uint256 batchSize = 50;
        address[] memory voters = new address[](batchSize);
        uint256[] memory balances = new uint256[](batchSize);
        
        for (uint256 i = 0; i < batchSize; i++) {
            voters[i] = address(uint160(i + 10000));
            balances[i] = INITIAL_BALANCE + i;
        }

        vm.prank(snapshotRole);
        governance.setVoterBalancesBatch(proposalId, voters, balances);

        // Verify all set
        for (uint256 i = 0; i < batchSize; i++) {
            assertEq(governance.getVotingPower(proposalId, voters[i]), balances[i]);
        }
    }

    function test_CancelProposal_EventEmitted() public {
        _createProposal();

        vm.prank(admin);
        vm.expectEmit(true, false, false, false);
        emit ProposalCancelled(proposalId);
        governance.cancelProposal(proposalId);
    }

    function test_CancelProposal_StatusChangeEvent() public {
        _createProposal();

        vm.prank(admin);
        vm.expectEmit(true, false, false, true);
        emit ProposalStatusChanged(proposalId, GovernanceContract.ProposalStatus.Pending, GovernanceContract.ProposalStatus.Cancelled);
        governance.cancelProposal(proposalId);
    }

    // ============ Additional Edge Case Tests ============

    function test_CreateProposal_EmptyFileUrl() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Title",
            "Description",
            "", // Empty fileUrl should be allowed
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        (
            ,
            ,
            string memory fileUrl,
            ,
            ,
            ,
            ,
            ,
            ,
        ) = governance.getProposal(id);

        assertEq(fileUrl, "");
    }

    function test_CreateProposal_EndTimeEqualsStartTime() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        uint256 startTime = block.timestamp + 1 days;

        vm.prank(proposer);
        vm.expectRevert("GovernanceContract: end time must be after start time");
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            startTime,
            startTime // Same as start time
        );
    }

    function test_SetVoterBalance_ZeroBalance() public {
        _createProposal();

        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, 0);

        assertEq(governance.getVotingPower(proposalId, voter1), 0);
    }

    function test_SetVoterBalancesBatch_DuplicateAddresses() public {
        _createProposal();
        
        address[] memory voters = new address[](3);
        uint256[] memory balances = new uint256[](3);
        
        voters[0] = voter1;
        voters[1] = voter1; // Duplicate
        voters[2] = voter2;
        
        balances[0] = INITIAL_BALANCE;
        balances[1] = INITIAL_BALANCE * 2; // Will overwrite first
        balances[2] = INITIAL_BALANCE;

        vm.prank(snapshotRole);
        governance.setVoterBalancesBatch(proposalId, voters, balances);

        // Last value should be used
        assertEq(governance.getVotingPower(proposalId, voter1), INITIAL_BALANCE * 2);
        assertEq(governance.getVotingPower(proposalId, voter2), INITIAL_BALANCE);
    }

    function test_Vote_ZeroBalanceSet() public {
        _createProposal();
        _startVoting();

        // Set zero balance explicitly
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, 0);

        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: no voting power");
        governance.vote(proposalId, 0);
    }

    function test_CreateProposal_VeryLargeQuorum() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        uint256 largeQuorum = type(uint256).max / 2; // Very large but not overflow

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            largeQuorum,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        (
            ,
            ,
            ,
            ,
            uint256 quorumReq,
            ,
            ,
            ,
            ,
        ) = governance.getProposal(id);

        assertEq(quorumReq, largeQuorum);
    }

    function test_SnapshotBlock_IsCurrentBlock() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        uint256 currentBlock = block.number;

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 snapshotBlock,
            ,
        ) = governance.getProposal(id);

        assertEq(snapshotBlock, currentBlock);
    }

    function test_RoleRevocation() public {
        // Grant role
        vm.prank(admin);
        governance.grantRole(governance.PROPOSER_ROLE(), voter1);
        assertTrue(governance.hasRole(governance.PROPOSER_ROLE(), voter1));

        // Revoke role
        vm.prank(admin);
        governance.revokeRole(governance.PROPOSER_ROLE(), voter1);
        assertFalse(governance.hasRole(governance.PROPOSER_ROLE(), voter1));

        // Should not be able to create proposal
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        vm.prank(voter1);
        vm.expectRevert();
        governance.createProposal(
            "Title",
            "Description",
            "https://example.com",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
    }

    function test_RoleRevocation_WhitelistRole() public {
        vm.prank(admin);
        governance.grantRole(governance.WHITELIST_ROLE(), voter1);
        
        vm.prank(voter1);
        governance.addToWhitelist(voter2);

        // Revoke role
        vm.prank(admin);
        governance.revokeRole(governance.WHITELIST_ROLE(), voter1);

        // Should not be able to add to whitelist
        vm.prank(voter1);
        vm.expectRevert();
        governance.addToWhitelist(voter3);
    }

    function test_ExecuteProposal_MultipleTimes() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        _endVoting();

        // First execution
        governance.executeProposal(proposalId);

        // Try to execute again (should fail)
        vm.expectRevert("GovernanceContract: proposal already finalized");
        governance.executeProposal(proposalId);
    }

    function test_Vote_AtExactStartTime() public {
        _createProposal();
        _setVoterBalances();

        // Move to exact start time
        (
            ,
            ,
            ,
            ,
            ,
            uint256 startTime,
            ,
            ,
            ,
        ) = governance.getProposal(proposalId);
        vm.warp(startTime);

        // Should be able to vote
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (bool hasVoted, ) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
    }

    function test_Vote_AtExactEndTime() public {
        _createProposal();
        _setVoterBalances();

        // Move to exact end time
        (
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 endTime,
            ,
            ,
        ) = governance.getProposal(proposalId);
        vm.warp(endTime);

        // Should be able to vote (endTime is inclusive based on <= check)
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (bool hasVoted, ) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
    }

    function test_Vote_AfterExactEndTime() public {
        _createProposal();
        _setVoterBalances();

        // Move to after end time
        (
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 endTime,
            ,
            ,
        ) = governance.getProposal(proposalId);
        vm.warp(endTime + 1);

        // Should not be able to vote
        vm.prank(voter1);
        vm.expectRevert("GovernanceContract: voting ended");
        governance.vote(proposalId, 0);
    }

    function test_GetProposalResults_WithZeroVotesForSomeOptions() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Only vote for option 0, options 1 and 2 get 0 votes
        vm.prank(voter1);
        governance.vote(proposalId, 0);

        (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        assertEq(optionVotes[0], INITIAL_BALANCE);
        assertEq(optionVotes[1], 0);
        assertEq(optionVotes[2], 0);
        assertEq(totalVotes, INITIAL_BALANCE);
        assertFalse(quorumMet); // Quorum is INITIAL_BALANCE * 2
        assertEq(winningOption, 0);
    }

    function test_SetVoterBalancesBatch_ExactMaxBatchSize() public {
        _createProposal();
        
        uint256 maxBatch = governance.MAX_BATCH_SIZE();
        address[] memory voters = new address[](maxBatch);
        uint256[] memory balances = new uint256[](maxBatch);
        
        for (uint256 i = 0; i < maxBatch; i++) {
            voters[i] = address(uint160(i + 20000));
            balances[i] = INITIAL_BALANCE + i;
        }

        vm.prank(snapshotRole);
        governance.setVoterBalancesBatch(proposalId, voters, balances);

        // Verify all set correctly
        for (uint256 i = 0; i < maxBatch; i++) {
            assertEq(governance.getVotingPower(proposalId, voters[i]), balances[i]);
        }
    }

    function test_SetVoterBalancesBatch_OverMaxBatchSize() public {
        _createProposal();
        
        uint256 maxBatch = governance.MAX_BATCH_SIZE();
        address[] memory voters = new address[](maxBatch + 1);
        uint256[] memory balances = new uint256[](maxBatch + 1);
        
        for (uint256 i = 0; i < maxBatch + 1; i++) {
            voters[i] = address(uint160(i + 30000));
            balances[i] = INITIAL_BALANCE;
        }

        vm.prank(snapshotRole);
        // Note: setVoterBalancesBatch doesn't check MAX_BATCH_SIZE, only whitelist functions do
        // This should still work
        governance.setVoterBalancesBatch(proposalId, voters, balances);
    }

    function test_Whitelist_AddRemoveAdd() public {
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        assertTrue(governance.whitelist(voter1));

        vm.prank(whitelistRole);
        governance.removeFromWhitelist(voter1);
        assertFalse(governance.whitelist(voter1));

        // Add again
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        assertTrue(governance.whitelist(voter1));
    }

    function test_UpdateWhitelistRequirement_ToggleMultipleTimes() public {
        // Toggle on
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);
        assertTrue(governance.requireWhitelist());

        // Toggle off
        vm.prank(admin);
        governance.updateWhitelistRequirement(false);
        assertFalse(governance.requireWhitelist());

        // Toggle on again
        vm.prank(admin);
        governance.updateWhitelistRequirement(true);
        assertTrue(governance.requireWhitelist());
    }

    function test_CancelProposal_WhenPaused() public {
        _createProposal();

        vm.prank(admin);
        governance.pause();

        vm.prank(admin);
        vm.expectRevert();
        governance.cancelProposal(proposalId);
    }

    function test_SetVoterBalancesBatch_WhenPaused() public {
        _createProposal();

        vm.prank(admin);
        governance.pause();

        address[] memory voters = new address[](1);
        uint256[] memory balances = new uint256[](1);
        voters[0] = voter1;
        balances[0] = INITIAL_BALANCE;

        vm.prank(snapshotRole);
        vm.expectRevert();
        governance.setVoterBalancesBatch(proposalId, voters, balances);
    }

    // ============ Reentrancy Tests ============

    // Note: The vote() function uses nonReentrant modifier
    // ReentrancyGuardUpgradeable prevents reentrant calls
    // This is tested implicitly through the nonReentrant modifier
    // Explicit reentrancy attack would require a malicious contract
    // which is complex to set up and the guard should prevent it

    // ============ Additional Validation Tests ============

    function test_CreateProposal_WithVeryLongStrings() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        // Create very long strings
        string memory longTitle = string(new bytes(1000));
        string memory longDescription = string(new bytes(5000));
        string memory longFileUrl = string(new bytes(2000));

        vm.prank(proposer);
        uint256 id = governance.createProposal(
            longTitle,
            longDescription,
            longFileUrl,
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );

        assertEq(id, 1);
    }

    function test_GetProposalResults_AllOptionsHaveZeroVotes() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Don't vote at all
        (
            uint256[] memory optionVotes,
            uint256 totalVotes,
            bool quorumMet,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        assertEq(optionVotes.length, 3);
        assertEq(optionVotes[0], 0);
        assertEq(optionVotes[1], 0);
        assertEq(optionVotes[2], 0);
        assertEq(totalVotes, 0);
        assertFalse(quorumMet);
        assertEq(winningOption, 0); // First option wins in tie
    }

    function test_GetProposalResults_AllOptionsTied() public {
        _createProposal();
        
        // Set same balance for all voters
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter2, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter3, INITIAL_BALANCE);

        _startVoting();

        // Vote for different options with same power
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 1);
        vm.prank(voter3);
        governance.vote(proposalId, 2);

        (
            uint256[] memory optionVotes,
            ,
            ,
            uint256 winningOption
        ) = governance.getProposalResults(proposalId);

        // All have same votes
        assertEq(optionVotes[0], INITIAL_BALANCE);
        assertEq(optionVotes[1], INITIAL_BALANCE);
        assertEq(optionVotes[2], INITIAL_BALANCE);
        // First option with max votes wins (option 0)
        assertEq(winningOption, 0);
    }

    function test_NextProposalId_Increments() public {
        string[] memory options = new string[](2);
        options[0] = "Yes";
        options[1] = "No";

        assertEq(governance.nextProposalId(), 1);

        vm.prank(proposer);
        governance.createProposal(
            "Proposal 1",
            "Description 1",
            "https://example.com/1",
            options,
            1000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
        assertEq(governance.nextProposalId(), 2);

        vm.prank(proposer);
        governance.createProposal(
            "Proposal 2",
            "Description 2",
            "https://example.com/2",
            options,
            2000,
            block.timestamp + 1 days,
            block.timestamp + 7 days
        );
        assertEq(governance.nextProposalId(), 3);
    }

    function test_Whitelist_CheckAfterRoleRevocation() public {
        vm.prank(whitelistRole);
        governance.addToWhitelist(voter1);
        assertTrue(governance.whitelist(voter1));

        // Revoke whitelist role
        vm.prank(admin);
        governance.revokeRole(governance.WHITELIST_ROLE(), whitelistRole);

        // Whitelist entry should still exist (role revocation doesn't remove entries)
        assertTrue(governance.whitelist(voter1));

        // But can't add new entries
        vm.prank(whitelistRole);
        vm.expectRevert();
        governance.addToWhitelist(voter2);
    }

    // ============ Additional Missing Test Cases ============

    function test_GetVoteInfo_Voted() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();

        // Vote for option 1
        vm.prank(voter1);
        governance.vote(proposalId, 1);

        // Check vote info
        (bool hasVoted, uint256 choice) = governance.getVoteInfo(proposalId, voter1);
        assertTrue(hasVoted);
        assertEq(choice, 1);
    }

    function test_SetVoterBalance_AfterVotingStarted() public {
        _createProposal();
        _startVoting();

        // Set balance after voting started - should still work
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);

        assertEq(governance.getVotingPower(proposalId, voter1), INITIAL_BALANCE);

        // Should be able to vote with the set balance
        vm.prank(voter1);
        governance.vote(proposalId, 0);
    }

    function test_ExecuteProposal_AtExactEndTime() public {
        _createProposal();
        _setVoterBalances();
        _startVoting();
        
        vm.prank(voter1);
        governance.vote(proposalId, 0);
        vm.prank(voter2);
        governance.vote(proposalId, 0);

        // Move to exact end time
        (
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 endTime,
            ,
            ,
        ) = governance.getProposal(proposalId);
        vm.warp(endTime);

        // Should fail because block.timestamp > endTime is required (not >=)
        vm.expectRevert("GovernanceContract: voting not ended");
        governance.executeProposal(proposalId);
    }

    function test_CancelProposal_AtExactStartTime() public {
        _createProposal();

        // Move to exact start time
        (
            ,
            ,
            ,
            ,
            ,
            uint256 startTime,
            ,
            ,
            ,
        ) = governance.getProposal(proposalId);
        vm.warp(startTime);

        // At exact start time, if status is still Pending, cancellation should work
        // But if someone votes first (status becomes Active), then cancellation should fail
        // Since no one has voted, status is still Pending, so cancellation should succeed
        vm.prank(admin);
        governance.cancelProposal(proposalId);
        
        // Verify proposal was cancelled
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            GovernanceContract.ProposalStatus status,
            uint256 totalVotes
        ) = governance.getProposal(proposalId);
        assertTrue(status == GovernanceContract.ProposalStatus.Cancelled);
    }

    // ============ Helper Functions ============

    function _createProposal() internal {
        string[] memory options = new string[](3);
        options[0] = "Yes";
        options[1] = "No";
        options[2] = "Abstain";

        uint256 startTime = block.timestamp + 1 days;
        uint256 endTime = block.timestamp + 7 days;
        uint256 quorum = INITIAL_BALANCE * 2; // Require 2x initial balance

        vm.prank(proposer);
        proposalId = governance.createProposal(
            "Test Proposal",
            "This is a test proposal",
            "https://example.com/proposal.pdf",
            options,
            quorum,
            startTime,
            endTime
        );
    }

    function _setVoterBalances() internal {
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter1, INITIAL_BALANCE);
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter2, INITIAL_BALANCE * 2);
        vm.prank(snapshotRole);
        governance.setVoterBalance(proposalId, voter3, INITIAL_BALANCE / 2);
    }

    function _startVoting() internal {
        vm.warp(block.timestamp + 1 days + 1);
    }

    function _endVoting() internal {
        vm.warp(block.timestamp + 7 days);
    }
}
