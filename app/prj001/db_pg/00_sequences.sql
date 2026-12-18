-- PRJ-001 P07-A | ADR-DEV-018 Q4·Q5·Q13 | PostgreSQL 16 bundle. No trigger, no migration tool.
-- Replaces db/02_lab.sql's lab_seq table (autoincrement + insert 999) with one shared sequence. The engine draws
-- numbers with SELECT nextval('lab_seq') (lib/business_engine.rb uid). Numbers skipped by rolled-back requests are
-- not reused, the same as SQLite autoincrement. First value 1000, the same as SQLite.
create sequence lab_seq as bigint start with 1000 minvalue 1;
