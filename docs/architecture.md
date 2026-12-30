# Architecture

A working design with an endpoint of our own, not a description of something that exists. Statements marked **Assumption** are untested. **What is used for now is the [Patroni bundle](decisions/0006-patroni-bundle.md)**: no local endpoint, etcd in the place of our own Raft, and apps that find the leader through their connection string.

```mermaid
flowchart LR
  subgraph A["Site A"]
    appA["App"] --> epA["Local endpoint"]
    epA --> pgA[("Postgres<br/>leader")]
  end
  subgraph B["Site B"]
    appB["App"] --> epB["Local endpoint"]
    epB -->|safe reads| pgB[("Postgres<br/>standby")]
  end
  subgraph C["Site C"]
    appC["App"] --> epC["Local endpoint"]
    epC -->|safe reads| pgC[("Postgres<br/>standby")]
  end
  epB -->|writes| pgA
  epC -->|writes| pgA
  pgA ==>|"WAL, commit waits for one"| pgB
  pgA ==>|WAL| pgC
  epA <-.->|Raft| epB
  epB <-.->|Raft| epC
  epA <-.->|Raft| epC
```

## Parts

- **Postgres**, unmodified, at each of three sites. One leader; two physical standbys.
- **Local endpoint** at each site. It speaks the Postgres wire protocol, knows who the leader is, and forwards. On hold since [phase 2](../ROADMAP.md): the driver finds the leader itself.
- **Raft** between the sites decides who leads. It carries only control state (leader, term, membership), never table data.
- **Links between sites**, encrypted. The transport is open ([ADR 0004](decisions/0004-iroh-transport.md)).

## Where the leader should be

Distance to the leader costs more than quorum commit does. An app waits one round trip per statement, and the commit adds one more round trip between the leader and its nearest standby:

> transaction latency ≈ (statements + BEGIN + COMMIT) × round trip to the leader + round trip from the leader to its nearest standby

**Calculated, not measured**, with every link at the same round trip and server time ignored:

| Round trip | One write beside the leader | One write, remote | 20 statements, remote |
| ---: | ---: | ---: | ---: |
| 10 ms | 10 ms | 40 ms | 230 ms |
| 30 ms | 30 ms | 120 ms | 690 ms |
| 70 ms | 70 ms | 280 ms | 1,610 ms |
| 150 ms | 150 ms | 600 ms | 3,450 ms |

"One write" is a single SQLAlchemy transaction: `BEGIN`, `INSERT`, `COMMIT`.

If each app writes from one home site, putting that app's leader at its home site removes the remote columns entirely in normal operation. [ADR 0005](decisions/0005-leader-placement.md) decides this.

## Write flow

```mermaid
sequenceDiagram
  participant App
  participant E as Local endpoint
  participant L as Leader
  participant S as Nearest standby
  App->>E: BEGIN, statements
  E->>L: forward each one
  L-->>App: results
  App->>E: COMMIT
  E->>L: COMMIT
  L->>L: flush WAL locally
  L->>S: stream WAL
  S-->>L: flushed
  L-->>E: COMMIT, no warning
  E-->>App: COMMIT
```

- The endpoint reports a commit only after Postgres does.
- **Postgres's word alone is not enough.** If the wait for a standby is canceled, Postgres reports success with a warning (SQLSTATE class 01) although no other site may have the commit. The endpoint must treat that as "result unknown". See [failure modes](failure-modes.md#client-disconnects-or-cancels-during-commit).
- If the connection breaks after `COMMIT` was sent and before the answer, the result is unknown. The endpoint returns an error and never retries.

## Read flow

A read may use the local standby only when it can't write and staleness is acceptable. The safe default is the leader.

| Statement | Goes to |
| :--- | :--- |
| Inside `BEGIN` (read/write) | Leader: a later statement might write |
| Inside `BEGIN READ ONLY` | Local standby |
| Single `SELECT` outside a transaction | Leader, until read-your-own-writes is solved; then the local standby if it calls only functions known to be safe |
| `SELECT ... FOR UPDATE/SHARE`, `nextval()`, advisory locks, unknown functions | Leader |
| Everything else | Leader |

SQLAlchemy opens a transaction even for a plain read, so **by default all of its reads go to the leader**. Apps opt in to local reads with one option ([compatibility](compatibility.md#reads-from-the-local-standby)). `BEGIN READ ONLY` is enforced by Postgres, which makes it a better signal than guessing from SQL text.

**Read-your-own-writes.** Options, to be compared in phase 1:

1. After a write, the session reads from the leader for a while. Simple, but "a while" is a guess.
2. Remember the leader's WAL position after each commit, and have the standby wait for it before reading. PostgreSQL 19 adds [`WAIT FOR LSN`](https://www.postgresql.org/docs/19/sql-wait-for.html) for this. Preferred. It works per session, so it doesn't help when the next request uses another connection.
3. `synchronous_commit = remote_apply`. With `ANY 1` it guarantees only *some* standby has applied the write, not the local one.

## Failover flow

1. The leader's lease expires at the other sites.
2. A candidate asks for votes in a new Raft term. **Before voting, a node stops receiving WAL from the old leader** and only then reports its timeline and flushed WAL position. Otherwise the old leader could still get a commit confirmed by a node that has already voted.
3. The vote succeeds only with a majority (two of three), and only for a candidate whose WAL is at least as far along as every voter's. Every acknowledged commit is on two of three nodes, so any two voters include one that has it.
4. The old leader is fenced. If it can't reach a majority it must stop accepting writes *before* its lease can expire elsewhere, using its own monotonic clock.
5. The new leader sets `synchronous_standby_names` to the other two sites, promotes, and only then accepts writes.
6. Endpoints hold new transactions for a short, limited time, then fail them. Transactions that were in progress fail; the app retries them, as after any lost connection.
7. The old leader returns as a standby, using `pg_rewind` or a fresh copy. A crashed leader always starts read-only until Raft says it still leads.

**Assumption:** Raft timeouts must be raised for 150 ms links. Typical defaults are meant for one data center.

## Open questions

- What write latency is acceptable? Targets follow the baseline results.
- How much of LISTEN/NOTIFY, session state and COPY must work in the first version? ([compatibility](compatibility.md))
