-- One write the way SQLAlchemy sends it: BEGIN, the statement, COMMIT. Three round trips.
\set id random(1, 100000)
BEGIN;
INSERT INTO events (account_id, payload) VALUES (:id, 'benchmark');
COMMIT;
