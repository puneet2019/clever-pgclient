-- Types, tables and functions of tests/compsend. chg() gives a composite another first field of the same place and the same look: a float8 under a domain, whose bytes an int8 fits; home() takes it back.
SET client_min_messages = warning;
CREATE DOMAIN df AS float8;
CREATE TYPE p AS (a int8, b text);
CREATE TYPE q AS (a int8, b text);
CREATE TYPE five AS (a int8, b text, c int4, d float8, e bool);
CREATE TYPE nest AS (x p, l p[], n int4);
CREATE TYPE pr AS RANGE (subtype = p);
CREATE TYPE bare AS ();
-- int2 and oid, which no function of params() has as its own type, in every sort of place
CREATE DOMAIN ds AS int2;
CREATE TYPE sr AS RANGE (subtype = int2, multirange_type_name = srm);
CREATE TYPE small AS (s int2, o oid, d ds, l int2[], ol oid[], r sr, m srm, rr sr[]);
CREATE DOMAIN dp AS p;
CREATE TABLE o (g int8, v text);
CREATE TABLE flat (a int8, b text);
CREATE TABLE u (g int4 UNIQUE DEFERRABLE INITIALLY DEFERRED);
CREATE FUNCTION alt(t text, d text) RETURNS int4 LANGUAGE plpgsql AS $$BEGIN
  EXECUTE format('ALTER TYPE %s DROP ATTRIBUTE a, DROP ATTRIBUTE b, ADD ATTRIBUTE a %s, ADD ATTRIBUTE b text', t, d); RETURN 1; END$$;
CREATE FUNCTION chg(t text) RETURNS int4 LANGUAGE sql AS $$ SELECT alt(t, 'df') $$;
CREATE FUNCTION home(t text) RETURNS int4 LANGUAGE sql AS $$ SELECT alt(t, 'int8') $$;
-- each takes the field out of its value in a statement that the session keeps
CREATE FUNCTION par(x p) RETURNS int8 LANGUAGE plpgsql AS $$BEGIN RETURN (x).a; END$$;
CREATE FUNCTION ins(x p) RETURNS int8 LANGUAGE plpgsql AS $$DECLARE r int8; BEGIN SELECT (v).a INTO r FROM (SELECT x AS v OFFSET 0) z; RETURN r; END$$;
-- stores its value, commits, and then the type changes
CREATE PROCEDURE keep(v p) LANGUAGE plpgsql AS $$BEGIN INSERT INTO o VALUES (1, v::text); COMMIT; PERFORM chg('p'); END$$;
CREATE PROCEDURE done() LANGUAGE plpgsql AS $$BEGIN COMMIT; END$$;
-- a type of this name, with a function that takes a field of it and one that makes a value of it; home() of that name drops its fields and makes them again
CREATE FUNCTION made(t text) RETURNS int4 LANGUAGE plpgsql AS $f$BEGIN
  EXECUTE format('CREATE TYPE %s AS (a int8, b text)', t);
  EXECUTE format('CREATE FUNCTION par_%s(v %s) RETURNS int8 LANGUAGE plpgsql AS $$BEGIN RETURN (v).a; END$$', t, t);
  EXECUTE format('CREATE FUNCTION mk_%s() RETURNS %s LANGUAGE plpgsql AS $$DECLARE r %s; BEGIN r.a := 1; r.b := ''xy''; RETURN r; END$$', t, t, t); RETURN 1; END$f$;
-- so many fields that the second check of them takes some milliseconds
DO $$DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['wide', 'wideb', 'widec', 'wided'] LOOP EXECUTE 'CREATE TYPE ' || n || ' AS (' || (SELECT string_agg('f' || i || ' int8', ', ') FROM generate_series(1, 1500) i) || ')'; END LOOP; END$$;
-- a statement takes all four
CREATE FUNCTION wides(a wide, b wideb, c widec, d wided) RETURNS text LANGUAGE plpgsql AS $$BEGIN RETURN (a).f7::text; END$$;
-- a field that its domain refuses
CREATE DOMAIN pos AS int8 CHECK (VALUE > 0);
CREATE TYPE chk AS (a pos);
-- so many types that one statement has more than the messages of the check have room for besides
DO $$BEGIN FOR i IN 1..300 LOOP EXECUTE format('CREATE TYPE m%s AS (a int8)', i); END LOOP; END$$;
-- the columns of a table, the same by their names and types
CREATE FUNCTION afresh() RETURNS int4 LANGUAGE plpgsql AS $$BEGIN ALTER TABLE flat DROP a, DROP b, ADD a int8, ADD b text; RETURN 1; END$$;
-- what another session does at a place that the statement chooses: tell(n) has the session of helper() run the command n, and comes back when that is committed. late(n) does it while the statement is planned (IMMUTABLE: the server calls it there),
-- soon(n) while it runs. The session hears of a change when it opens a table that its transaction has not opened: bell
CREATE TABLE stop (x int4);
CREATE TABLE cmds (n int4, cmd text);
INSERT INTO cmds VALUES (1, 'ALTER TYPE zz ALTER ATTRIBUTE a TYPE int8'), (2, 'DROP TYPE zz CASCADE'), (3, 'DROP TYPE zz CASCADE; CREATE TYPE zz AS (a int8, b text)'), (4, 'ALTER TYPE zz ADD ATTRIBUTE c int4'),
  (5, 'REVOKE EXECUTE ON FUNCTION pg_catalog.currtid2(text, tid) FROM PUBLIC');
DO $$BEGIN FOR i IN 1..40 LOOP EXECUTE format('CREATE TABLE bell%s (x int4)', i); END LOOP; END$$;
CREATE FUNCTION tell(n int4) RETURNS int4 LANGUAGE plpgsql AS $$DECLARE t0 timestamptz := clock_timestamp(); BEGIN
  LOOP EXIT WHEN NOT EXISTS (SELECT FROM pg_locks WHERE locktype = 'advisory' AND classid = 78 AND objid = n); PERFORM pg_sleep(0.0005); END LOOP;
  PERFORM pg_advisory_lock(77, n);
  LOOP
    EXIT WHEN EXISTS (SELECT FROM pg_locks WHERE locktype = 'advisory' AND classid = 78 AND objid = n AND granted);
    IF clock_timestamp() > t0 + interval '20 s' THEN PERFORM pg_advisory_unlock(77, n); RAISE EXCEPTION 'helper() does not answer'; END IF;
    PERFORM pg_sleep(0.0005);
  END LOOP;
  PERFORM pg_advisory_unlock(77, n); RETURN n; END$$;
CREATE PROCEDURE helper() LANGUAGE plpgsql AS $$DECLARE k int4; c text; BEGIN
  LOOP
    EXIT WHEN EXISTS (SELECT FROM stop);
    k := (SELECT objid::int8::int4 FROM pg_locks WHERE locktype = 'advisory' AND classid = 77 LIMIT 1);
    IF k IS NOT NULL THEN
      SELECT cmd INTO c FROM cmds WHERE n = k; EXECUTE c; COMMIT;
      PERFORM pg_advisory_lock(78, k);
      LOOP EXIT WHEN NOT EXISTS (SELECT FROM pg_locks WHERE locktype = 'advisory' AND classid = 77 AND objid = k); PERFORM pg_sleep(0.0005); END LOOP;
      PERFORM pg_advisory_unlock(78, k);
    END IF;
    COMMIT; PERFORM pg_sleep(0.001);
  END LOOP; END$$;
CREATE FUNCTION bell(n int4) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$BEGIN EXECUTE format('SELECT 1 FROM bell%s', n); RETURN ''; END$$;
CREATE FUNCTION late(n int4) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$BEGIN PERFORM tell(n); RETURN bell(n); END$$;
CREATE FUNCTION soon(n int4) RETURNS text LANGUAGE plpgsql AS $$BEGIN PERFORM tell(n); RETURN ''; END$$;
-- a command that cut.pl runs in the middle of the next learnTypes()
CREATE TABLE nexts (cmd text);
CREATE FUNCTION due() RETURNS int4 LANGUAGE plpgsql AS $$DECLARE c text; BEGIN DELETE FROM nexts RETURNING cmd INTO c; IF c IS NOT NULL THEN EXECUTE c; RETURN 1; END IF; RETURN 0; END$$;
-- a storm: changed in place and back, over and over
CREATE PROCEDURE backs() LANGUAGE plpgsql AS $$BEGIN
  LOOP
    EXIT WHEN EXISTS (SELECT FROM stop);
    ALTER TYPE zz ALTER ATTRIBUTE a TYPE df; COMMIT; PERFORM pg_sleep(random() * 0.004);
    ALTER TYPE zz ALTER ATTRIBUTE a TYPE int8; COMMIT; PERFORM pg_sleep(random() * 0.04);
  END LOOP; END$$;
CREATE FUNCTION hold() RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$BEGIN PERFORM pg_sleep(random() * 0.004); RETURN bell(1 + floor(random() * 40)::int4); END$$;
CREATE TYPE zz AS (a int8, b text);
-- fields that are never NULL
CREATE DOMAIN nnt AS text NOT NULL;
CREATE DOMAIN nnc AS int8 CHECK (VALUE IS NOT NULL);
CREATE TYPE nn AS (a nnt, b nnc);
CREATE ROLE poor LOGIN;
GRANT SELECT ON o TO poor;
CREATE FUNCTION chgm(i int4) RETURNS int4 LANGUAGE plpgsql AS $$BEGIN EXECUTE format('ALTER TYPE m%s ALTER ATTRIBUTE a TYPE int8', i); RETURN 1; END$$;
-- a statement that alters a type in place while it runs, in the transaction that made it; in a block with EXCEPTION the server counts that as a transaction of its own
CREATE FUNCTION inplace(t text, d text) RETURNS text LANGUAGE plpgsql AS $$BEGIN EXECUTE format('ALTER TYPE %s ALTER ATTRIBUTE a TYPE %s', t, d); RETURN ''; END$$;
CREATE FUNCTION inblock(t text, d text) RETURNS text LANGUAGE plpgsql AS $$BEGIN EXECUTE format('ALTER TYPE %s ALTER ATTRIBUTE a TYPE %s', t, d); RETURN ''; EXCEPTION WHEN division_by_zero THEN RETURN 'no'; END$$;
