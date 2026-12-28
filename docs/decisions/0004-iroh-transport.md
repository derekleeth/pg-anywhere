# 0004: iroh for links between sites

Status: **proposed**. To be decided in phase 5, after comparing it on real servers.

## Context

Sites need encrypted links for replication, forwarded queries and Raft. Setup should be simple, including where a site is behind NAT.

## Proposal

Use [iroh](https://iroh.computer/blog/v1), a Rust library that connects nodes by public key over QUIC. Version 1.0 was released in June 2026 and is licensed MIT or Apache 2.0.

| | iroh | WireGuard | Direct TLS |
| :--- | :--- | :--- | :--- |
| Runs as | Library inside our binary | Kernel or separate service | Built into Postgres |
| Extra to install | Nothing | WireGuard at each site | Nothing |
| Behind NAT | Hole punching, with relays as fallback | Needs one reachable end | Needs an open port |
| Identity | Public keys | Public keys | Certificates |
| Stock Postgres replication | Through a local tunnel | Works as is | Works as is |
| Works without our binary | No | Yes | Yes |

## Concerns

- If traffic falls back to a relay, the relay's location adds latency to every commit, and the relay becomes something to run and depend on.
- Replication would pass through an extra process in user space. The cost is unknown until measured.
- Data center servers usually have public addresses, where NAT traversal, iroh's main advantage, matters less.
- If the link lives in our binary, a crash of the binary also stops replication.

## Until then

Phases 1 to 4 use direct TLS or WireGuard, so that the transport never blocks other work.
