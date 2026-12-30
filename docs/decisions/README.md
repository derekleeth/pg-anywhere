# Decisions

| ADR | Decision | Status |
| :--- | :--- | :--- |
| [0001](0001-single-leader.md) | One leader executes all writes | Accepted |
| [0002](0002-physical-replication.md) | Physical streaming replication moves the data | Accepted |
| [0003](0003-synchronous-quorum-commit.md) | A commit waits for one other site | Accepted, latency to be measured |
| [0004](0004-iroh-transport.md) | iroh for links between sites | Proposed |
| [0005](0005-leader-placement.md) | Each app's leader lives where the app writes | Accepted |
| [0006](0006-patroni-bundle.md) | Build on the Patroni bundle, without a proxy of our own | Accepted |

"Accepted" means the working design. Benchmark results can reopen any of them.
