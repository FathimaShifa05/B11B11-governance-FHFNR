# GovernanceContract

A token-based governance smart contract with snapshot voting mechanism.

## Features

- **Proposal Creation**: Create proposals with title, description, file URL, and multiple choice options
- **Snapshot Voting**: Voting power is determined by token balance at proposal start block (Option 1 implementation)
- **Quorum Requirement**: Proposals must meet minimum vote threshold to pass
- **Time-based Voting**: Proposals have configurable start and end timestamps
- **Single Choice Voting**: Each voter can select one option per proposal
- **Token Movement Protection**: Token transfers during voting period don't affect voting power (snapshot at proposal start)
- **Optional Whitelisting**: Can restrict voting to whitelisted addresses only

## Architecture

### Snapshot Mechanism (Option 1)

The contract implements **Option 1: Snapshot at Proposal Start**:

1. When a proposal is created, the current block number is stored as the snapshot block
2. Voting power is determined by token balance at that snapshot block
3. Token movements during the voting period do not affect voting power
4. Balances can be set off-chain (using archive nodes) via `setVoterBalance()` or `setVoterBalancesBatch()`
5. As a fallback, if balances aren't set, the contract uses current balance (for recent snapshots)

### Proposal Structure

Each proposal contains:
- `title`: Proposal title
- `description`: Detailed description
- `fileUrl`: URL to proposal documentation
- `options[]`: Array of voting options (minimum 2)
- `quorumRequirement`: Minimum votes needed (absolute number)
- `startTime`: Voting start timestamp
- `endTime`: Voting end timestamp
- `snapshotBlock`: Block number for voting power snapshot
- `status`: Current proposal status (Pending, Active, Succeeded, Defeated, Executed, Cancelled)

### Roles

- `ADMIN_ROLE`: Can pause/unpause, cancel proposals, update whitelist requirement
- `PROPOSER_ROLE`: Can create proposals
- `SNAPSHOT_ROLE`: Can set voter balances at snapshot block
- `WHITELIST_ROLE`: Can add/remove addresses from whitelist

## Setup

### Prerequisites

- Foundry
- Git submodules initialized

### Installation

1. Initialize git submodules:
```bash
# If submodules are already in .gitmodules:
git submodule update --init --recursive

# OR if you need to add them manually:
git submodule add https://github.com/OpenZeppelin/openzeppelin-contracts-upgradeable lib/openzeppelin-contracts-upgradeable
git submodule add https://github.com/OpenZeppelin/openzeppelin-contracts lib/openzeppelin-contracts
git submodule add https://github.com/OpenZeppelin/openzeppelin-foundry-upgrades lib/openzeppelin-foundry-upgrades
```

2. Install dependencies (if using npm):
```bash
npm install
```

**Note**: If OpenZeppelin libraries exist in parent directories (e.g., `../PayoutsContract/lib/`), you can create symlinks or copy them to avoid re-downloading.

### Build

```bash
forge build
```

### Test

```bash
forge test
```

### Deploy

Set environment variables:
```bash
export PRIVATE_KEY=your_private_key
export VOTING_TOKEN=0x... # Address of ERC20 token
export ADMIN_ADDRESS=0x... # Admin address
```

Deploy:
```bash
forge script script/DeployGovernance.s.sol:DeployGovernance --rpc-url $RPC_URL --broadcast
```

## Usage

### Creating a Proposal

```solidity
string[] memory options = new string[](3);
options[0] = "Yes";
options[1] = "No";
options[2] = "Abstain";

uint256 proposalId = governance.createProposal(
    "Proposal Title",
    "Detailed description",
    "https://example.com/proposal.pdf",
    options,
    1000 * 10**18, // quorum requirement
    block.timestamp + 1 days, // start time
    block.timestamp + 7 days  // end time
);
```

### Setting Voter Balances (Snapshot)

For accurate snapshots, set voter balances at the snapshot block (calculated off-chain):

```solidity
// Single voter
governance.setVoterBalance(proposalId, voterAddress, balanceAtSnapshot);

// Batch
address[] memory voters = [...];
uint256[] memory balances = [...];
governance.setVoterBalancesBatch(proposalId, voters, balances);
```

### Voting

```solidity
governance.vote(proposalId, optionIndex); // 0-based index
```

### Executing Proposal

After voting ends, anyone can execute the proposal to finalize the status:

```solidity
governance.executeProposal(proposalId);
```

### Whitelisting (Optional)

Enable whitelist requirement (admin only):

```solidity
governance.updateWhitelistRequirement(true);
```

Add/remove addresses from whitelist:

```solidity
// Single address
governance.addToWhitelist(voterAddress);
governance.removeFromWhitelist(voterAddress);

// Batch operations
address[] memory voters = [...];
governance.batchAddToWhitelist(voters);
governance.batchRemoveFromWhitelist(voters);
```

When whitelist is enabled, only whitelisted addresses can vote.

## Handling Token Movements

### How It Works

1. **At Proposal Creation**: Snapshot block number is stored
2. **During Voting**: 
   - If balances are set via `setVoterBalance()`, those are used
   - If not set, current balance is used as fallback (for recent snapshots)
   - Token transfers during voting don't affect already-set voting power
3. **Best Practice**: Use off-chain calculation with archive nodes to set balances accurately

### Example Scenario

1. Proposal created at block 1000 (snapshot block = 1000)
2. Alice has 1000 tokens at block 1000
3. Alice transfers 500 tokens to Bob at block 1050 (during voting)
4. Alice's voting power remains 1000 (snapshot balance)
5. Bob's voting power depends on:
   - If set via `setVoterBalance()`: Uses that value
   - If not set: Uses current balance (500 tokens)

## Contract Functions

### Proposal Management
- `createProposal()` - Create a new proposal
- `cancelProposal()` - Cancel a proposal (admin only, before voting starts)

### Snapshot Management
- `setVoterBalance()` - Set voter balance at snapshot block
- `setVoterBalancesBatch()` - Set multiple voter balances

### Voting
- `vote()` - Cast a vote on a proposal

### Execution
- `executeProposal()` - Finalize proposal status based on results

### Whitelist Functions
- `updateWhitelistRequirement()` - Enable/disable whitelist requirement (admin only)
- `addToWhitelist()` - Add address to whitelist
- `removeFromWhitelist()` - Remove address from whitelist
- `batchAddToWhitelist()` - Batch add addresses to whitelist
- `batchRemoveFromWhitelist()` - Batch remove addresses from whitelist

### View Functions
- `getProposal()` - Get proposal details
- `getOptionVotes()` - Get vote count for an option
- `getVotingPower()` - Get voter's voting power at snapshot
- `getVoteInfo()` - Check if voter has voted and their choice
- `getProposalResults()` - Get complete proposal results
- `requireWhitelist()` - Check if whitelist is required
- `whitelist(address)` - Check if address is whitelisted

## Security Considerations

1. **Snapshot Accuracy**: For production, always set voter balances using off-chain calculations with archive nodes
2. **Quorum Requirements**: Set appropriate quorum to prevent low-participation proposals
3. **Time Windows**: Ensure adequate voting periods for participation
4. **Access Control**: Properly manage roles and permissions
5. **Pausability**: Contract can be paused by admin in emergency situations
6. **Whitelisting**: Use whitelisting to restrict voting to authorized participants when needed

## License

MIT
