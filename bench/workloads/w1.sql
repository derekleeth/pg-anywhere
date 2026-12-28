-- One autocommit write: one round trip to the leader.
\set id random(1, 100000)
INSERT INTO events (account_id, payload) VALUES (:id, 'benchmark');
