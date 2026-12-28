-- 20 statements, each waiting for the one before: 22 round trips with BEGIN and COMMIT.
-- Accounts are updated in ascending order, so concurrent transactions can't deadlock.
\set a0 random(1, 10000)
\set a1 random(10001, 20000)
\set a2 random(20001, 30000)
\set a3 random(30001, 40000)
\set a4 random(40001, 50000)
\set a5 random(50001, 60000)
\set a6 random(60001, 70000)
\set a7 random(70001, 80000)
\set a8 random(80001, 90000)
\set a9 random(90001, 100000)
BEGIN;
UPDATE accounts SET balance = balance + 1 WHERE id = :a0;
INSERT INTO events (account_id, payload) VALUES (:a0, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a1;
INSERT INTO events (account_id, payload) VALUES (:a1, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a2;
INSERT INTO events (account_id, payload) VALUES (:a2, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a3;
INSERT INTO events (account_id, payload) VALUES (:a3, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a4;
INSERT INTO events (account_id, payload) VALUES (:a4, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a5;
INSERT INTO events (account_id, payload) VALUES (:a5, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a6;
INSERT INTO events (account_id, payload) VALUES (:a6, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a7;
INSERT INTO events (account_id, payload) VALUES (:a7, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a8;
INSERT INTO events (account_id, payload) VALUES (:a8, 'benchmark');
UPDATE accounts SET balance = balance + 1 WHERE id = :a9;
INSERT INTO events (account_id, payload) VALUES (:a9, 'benchmark');
COMMIT;
