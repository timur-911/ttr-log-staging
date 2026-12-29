-- Rehearsal only: a tiny stand-in for the Umpires project's core schema,
-- with the columns sync-umpires.sh reads. Loaded into a throwaway database.
CREATE SCHEMA core;
CREATE TABLE core.officials(id int PRIMARY KEY, ittf_ump_id int, family_name text, first_name text);
CREATE TABLE core.associations(id int PRIMARY KEY, ittf_code text);
CREATE TABLE core.official_associations(official_id int, assc_id int, date_from date, date_to date);
CREATE TABLE core.assignments(event_id int, official_id int, role_code text, status text);
INSERT INTO core.officials VALUES (1, 111, 'ZHOU', 'Yi'), (2, NULL, 'O''BRIEN', 'Mary, Ann'), (3, 333, 'KHAN', NULL);
INSERT INTO core.associations VALUES (10,'CHN'),(20,'IRL'),(30,'KAZ');
INSERT INTO core.official_associations VALUES (1,10,'2000-01-01',NULL),(2,20,'2000-01-01','2010-01-01'),(2,30,'2010-01-02',NULL);
INSERT INTO core.assignments VALUES (153,1,'Umpire','assigned'),(153,2,'Umpire','withdrawn'),(153,3,'Referee','assigned'),(153,1,'Umpire','assigned'),(99,NULL,'Umpire','assigned');
