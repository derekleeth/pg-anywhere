# Failure modes

Expected behavior for the [design](architecture.md), with three sites and `ANY 1` quorum commit. These are requirements to test in phase 4, not observed results, except where it says "Checked".

| Failure | Acknowledged writes | Writes | Reads |
| :--- | :--- | :--- | :--- |
| Leader crashes | Kept | Paused until failover, then continue | Local standbys keep answering |
| Leader's site cut off | Kept | Stop in that site, continue in the other two | That site may serve stale reads |
| One standby slow or down | Kept | Continue, waiting for the other standby | Its lag grows, or the endpoint uses another node |
| Client disconnects or cancels during commit | Kept | That one result is unknown | Unaffected |
| Two sites lost | Kept on the survivor if it had them; see below | Refused | Survivor answers, possibly stale |

## Leader crash

- The two standbys elect the one with the most WAL. Any acknowledged commit is on at least one of them, so **both must take part**; one alone can't know whether it has everything.
- Transactions in progress fail. Endpoints hold new ones for a limited time.
- A commit that reached the leader but was never acknowledged may or may not survive. Both are correct.
- If the old leader restarts, it starts read-only. Postgres itself [marks waiting commits as complete after a restart](https://www.postgresql.org/docs/19/warm-standby.html), whether or not a standby has them, so it must not serve reads as leader until it has been confirmed or rewound.

## Network partition

- **Leader alone on one side:** it can't get a commit confirmed, so nothing new is acknowledged there. It must also fence itself, because it could still answer reads as if it led. The other two elect a leader.
- **Leader with one standby:** writes continue. The isolated site serves stale reads or none, depending on a maximum staleness setting, and refuses writes.
- **All three separated:** no site accepts writes.
- **One-way or flapping links:** a node that can hear but not answer must not trigger endless elections. Raft's pre-vote is meant for this.

## Slow standby

- `ANY 1` takes whichever standby answers first, so one slow standby doesn't slow commits.
- With one standby down and the other slow, every commit waits for the slow one. This must be visible in monitoring: the cluster is one failure away from stopping writes.
- A standby that stays away makes the leader keep WAL for it. `max_slot_wal_keep_size` must be set so the leader's disk doesn't fill; a standby that falls too far behind is copied afresh.

## Client disconnects or cancels during commit

The most surprising case, and one where forwarding what Postgres says is **not** enough.

**Checked** on 2026-12-28 with PostgreSQL 16 (`bench/bench.sh cancel`): with both standbys frozen, an `INSERT` was canceled while it waited for a standby. Postgres answered:

```text
WARNING:  canceling wait for synchronous replication due to user request
DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.
INSERT 0 1
```

The row was visible to other connections, and the command reported success. An app that ignores warnings believes the write is safe, and a leader crash at that moment would lose it. `synchronous_standby_names` doesn't prevent this, and Patroni [documents the same gap](https://patroni.github.io/latest/replication_modes.html).

Expected behavior:

- The endpoint doesn't forward a cancel request once a commit has been sent. For autocommit statements it can't tell whether the wait has begun, so the next rule still matters.
- If the answer carries that warning, the endpoint reports "commit result unknown", never success.
- If the client disconnects, the endpoint lets the commit finish and doesn't kill the server connection.
- After an unknown result, nothing retries automatically. An app that must know can store its own request ID in the same transaction and look for it. **Finding it isn't proof:** the old leader may be the only one that has it. The app has to write to that row and commit before it trusts it ([seen in the app test](app-test-results.md#retries-can-confirm-something-that-gets-lost)).
- Client timeouts are the usual cause, so they should be longer than the longest expected failover.

## Two sites lost

- The survivor refuses writes and answers reads marked as possibly stale.
- If the survivor was the leader, it has everything. If it was a standby, it may miss commits that only the two lost sites had. That exceeds the promise, which covers one lost site.
- Writes resume when a second site returns. An operator can force the survivor to lead, with a command that names the risk and reports the last WAL position it has.

## Not covered by replication

A wrong `DELETE`, a bad migration or corruption copied through WAL reaches every site. Backups with point-in-time recovery are still required.
