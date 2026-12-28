-- One primary key lookup, autocommit.
\set id random(1, 100000)
SELECT balance FROM accounts WHERE id = :id;
