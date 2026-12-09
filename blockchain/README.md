# BuildFi Contracts

Smart contracts for a construction crowdfunding platform. A contractor creates a project with a funding goal, a funding deadline and a list of milestones. Investors fund it in a stablecoin and receive a participation token in return. Milestones are validated and approved off-chain. Once approved, the contractor collects the milestone amount from the escrow.

## Contracts

| Contract | Role |
| --- | --- |
| `Escrow` | Holds the stablecoin. Creates projects, takes investments, refunds failed projects, pays out approved milestones. |
| `BuildToken` | ERC20 participation token shared by all projects. Only the `Escrow` that deployed it can mint and burn. Decimals mirror the stablecoin, so minting is 1:1. |
| `MilestoneOracle` | Stores milestone approvals reported off-chain so `Escrow` contract reads them to collect funds. |

## Architecture

```mermaid
classDiagram
    direction LR

    class IMilestoneOracle {
        <<interface>>
        +isApproved(uint256 projectId, uint256 milestoneId) bool
    }

    class MilestoneOracle {
        +address approver
        -bool approved by projectId and milestoneId
        +approveMilestone(uint256 projectId, uint256 milestoneId, bytes32 evidenceHash)
        +isApproved(uint256 projectId, uint256 milestoneId) bool
        +setApprover(address newApprover)
    }

    class Escrow {
        +IERC20Metadata stable
        +BuildToken buildToken
        +IMilestoneOracle oracle
        +Project projects by projectId
        +uint256 contributions by projectId and investor
        -uint256 _nextProjectId
        +createProject(uint256 fundingGoal, uint256 fundingDeadline, uint256[] milestonesAmounts) uint256
        +invest(uint256 projectId, uint256 amount)
        +refund(uint256 projectId)
        +collect(uint256 projectId, uint256[] milestoneIds)
    }

    class Project {
        <<struct>>
        address owner
        uint256 fundingGoal
        uint256 fundingDeadline
        uint256 totalFunded
        Milestone[] milestones
    }

    class Milestone {
        <<struct>>
        uint256 allocatedAmount
        MilestoneStatus status
    }

    class MilestoneStatus {
        <<enumeration>>
        PENDING
        COLLECTED
    }

    class BuildToken {
        +address escrow
        +decimals() uint8
        +mint(address to, uint256 amount)
        +burn(address from, uint256 amount)
    }

    class ERC20 {
        <<OpenZeppelin>>
    }

    class Ownable2Step {
        <<OpenZeppelin>>
    }

    class IERC20Metadata {
        <<interface>>
    }

    MilestoneOracle ..|> IMilestoneOracle
    MilestoneOracle --|> Ownable2Step
    BuildToken --|> ERC20
    Escrow ..> IMilestoneOracle : reads approvals
    Escrow *-- BuildToken : deploys, only minter
    Escrow --> IERC20Metadata : stable
    Escrow *-- Project : projects
    Project *-- Milestone
    Milestone --> MilestoneStatus
```

## Flow

```mermaid
sequenceDiagram
    actor Contractor
    actor Investor
    actor Backend as Backend (approver)
    participant Escrow
    participant Oracle as MilestoneOracle
    participant Token as BuildToken

    Contractor->>Escrow: createProject(goal, deadline, milestoneAmounts)
    Investor->>Escrow: invest(projectId, amount)
    Escrow->>Token: mint(investor, amount taken)

    alt goal reached
        Note over Backend: milestone approved off-chain
        Backend->>Oracle: approveMilestone(projectId, milestoneId, evidenceHash)
        Contractor->>Escrow: collect(projectId, milestoneIds)
        Escrow->>Oracle: isApproved(projectId, milestoneId)
        Escrow-->>Contractor: stablecoin for the approved milestones
    else deadline passed and goal missed
        Investor->>Escrow: refund(projectId)
        Escrow->>Token: burn(investor, contribution)
        Escrow-->>Investor: stablecoin back
    end
```

## Rules

- **Funding goal:** the milestone amounts must add up to the goal, every amount must be greater than zero, and the goal itself must be greater than zero.
- **Hard cap:** `invest` only takes what is missing to reach the goal and mints that amount. It reverts with `FundingGoalReached` once the goal is met.
- **All or nothing:** if the deadline passes with `totalFunded < fundingGoal`, each investor can call `refund`. Funding that reached the goal can be collected as soon as it is reached, without waiting for the deadline.
- **Refunds burn tokens:** `refund` returns the investor's recorded contribution and burns the same amount of `BUILD` from them, so they must still hold the tokens.
- **Collecting:** only the project owner can call `collect`. Each milestone must be `PENDING` and approved by the oracle. Collecting is partial and incremental: pick the approved milestones you want in one call.
- **Approvals:** only the oracle's `approver` can approve. Approvals are permanent, and approving the same milestone twice reverts. The `owner` (`Ownable2Step`) can rotate the approver.
- **Deadline:** `fundingDeadline` is a `block.timestamp` in seconds.

## Deployment order

1. Deploy `MilestoneOracle(owner, approver)`. Use a multisig as `owner` in production.
2. Deploy `Escrow(oracle, stable)`. This also deploys the `BuildToken`.

## Development

Requires Node and pnpm. Built with Hardhat 3 and OpenZeppelin. Tests are written in Solidity with `forge-std`, and most of them are fuzz tests.

```sh
pnpm install
pnpm hardhat test solidity
```

## Known limitations

- **Abandoned projects:** if the contractor stops delivering, funds that were not collected stay locked in the Escrow. There is no cancel or pro-rata refund.
- **Shared token:** `BUILD` is one ERC20 for all projects, so it does not identify the project it came from. Refund rights are tracked in `contributions`, not in token balances. An investor who sold tokens from a failed project can still refund by burning `BUILD` bought or earned elsewhere, and the buyer gets no refund right.
- **Approver key:** a leaked `approver` key can approve any milestone of a fully funded project. The `owner` should rotate it immediately.
- **Stablecoin:** the Escrow assumes a standard token, with no fee-on-transfer and no rebasing.
- **Milestone order:** milestones can be collected in any order.
- **Reading milestones:** the generated `projects(id)` getter leaves out the milestones array. There is no on-chain view for the milestones yet.
