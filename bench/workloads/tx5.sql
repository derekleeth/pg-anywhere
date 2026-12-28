-- 5 statements, each waiting for the one before: 7 round trips with BEGIN and COMMIT.
-- Accounts are updated in ascending order, so concurrent transactions can't deadlock.
\set a0 random(1, 50000)
\set a1 random(50001, 100000)
BEGIN;
UPDATE accounts SET balance = balance + 1 WHERE id = :a0;
INSERT INTO events (account_id, payload) VALUES (:a0, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a1;
INSERT INTO events (account_id, payload) VALUES (:a1, 'benchmark');
INSERT INTO events (account_id, payload) VALUES (:a0, 'benchmark');
COMMIT;
