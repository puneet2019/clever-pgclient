-- Types and tables of tests/copycomp
SET client_min_messages = warning;
CREATE TYPE mood AS ENUM ('sad', 'ok', 'so "so"');
CREATE DOMAIN word AS text;
CREATE DOMAIN posint AS int4 CHECK (VALUE > 0);
CREATE DOMAIN df AS float8;
CREATE TYPE p AS (a int8, b text);
CREATE DOMAIN dp AS p;
CREATE DOMAIN dpl AS p[];
CREATE TYPE pr AS RANGE (subtype = p, multirange_type_name = pmr);
CREATE TYPE r2 AS RANGE (subtype = int2, multirange_type_name = r2m);
CREATE TYPE ro AS RANGE (subtype = oid, multirange_type_name = rom);
CREATE TYPE bare AS ();
CREATE TYPE one AS (a int2);
CREATE TYPE odd AS (a int4, b inet, c box[]);
-- a field of every sort, by the numbers of fieldR() and fieldP() in main.clvr
CREATE TYPE big AS (f0 int2, f1 int4, f2 int8, f3 oid, f4 numeric, f5 float4, f6 float8, f7 bool, f8 text, f9 varchar(20), f10 char(3), f11 name, f12 json, f13 jsonb, f14 bytea, f15 uuid, f16 date, f17 time,
  f18 timestamp, f19 timestamptz, f20 interval, f21 mood, f22 word, f23 posint, f24 int4[], f25 text[], f26 uuid[], f27 int4range, f28 int4multirange, f29 numrange[], f30 int2[], f31 oid[], f32 r2, f33 ro, f34 inet,
  f35 p, f36 p[], f37 dp, f38 pr, f39 pmr, f40 pr[], f41 dpl, f42 dp[], f43 r2m, f44 ro[]);
CREATE TYPE deep AS (x big, l big[], n int4);
DO $$DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['v0', 'v1'] LOOP
  EXECUTE format('CREATE TABLE %s (i int4, c big, l big[], d deep)', t);
  EXECUTE format('CREATE TABLE %s_one (i int4, f35 p, f36 p[], f37 dp, f38 pr, f39 pmr, f40 pr[], f41 dpl, f42 dp[])', t);
END LOOP; END$$;
CREATE TABLE lines (i int4, c p[], e bare, z one[]);
-- what does not fit
CREATE TYPE nest AS (x p, l p[], n int4);
CREATE TABLE w (c p, n nest, l p[], r pr, o odd, i int4, s one, q int4[], m one[]);
-- a type that changes: a table, one with a trigger that takes a new lock for each row, a view whose composite comes from a function (no table uses the type then, so its field can be altered in place)
DO $$BEGIN FOR i IN 1..40 LOOP EXECUTE format('CREATE TABLE bell%s (x int4)', i); END LOOP; END$$;
CREATE TABLE seen (i int4, v text);
CREATE ROLE poor LOGIN;
CREATE FUNCTION rings() RETURNS trigger LANGUAGE plpgsql AS $$BEGIN EXECUTE format('SELECT 1 FROM bell%s', NEW.i); EXECUTE 'INSERT INTO seen VALUES ($1, $2::text)' USING NEW.i, NEW.c; RETURN NEW; END$$;
-- has the COPY read the row n? (its trigger holds a lock on bell<n> to the end of the transaction)
CREATE FUNCTION reached(n int4) RETURNS bool LANGUAGE plpgsql AS $$DECLARE t0 timestamptz := clock_timestamp(); BEGIN
  LOOP
    IF EXISTS (SELECT FROM pg_locks WHERE relation = ('bell' || n)::regclass) THEN RETURN true; END IF;
    IF clock_timestamp() > t0 + interval '3 s' THEN RETURN false; END IF;
    PERFORM pg_sleep(0.001);
  END LOOP; END$$;
-- the types z, zn, zr and dz and their tables, made anew (an altered type uses up its 1,600 numbers of fields, also those of fields that were dropped)
CREATE FUNCTION again() RETURNS int4 LANGUAGE plpgsql AS $$DECLARE t text; BEGIN
  DROP TYPE IF EXISTS z, zn CASCADE; DROP TYPE IF EXISTS zr CASCADE;
  CREATE TYPE z AS (a int8, b text); CREATE TYPE zn AS (x z, l z[]); CREATE TYPE zr AS RANGE (subtype = z); CREATE DOMAIN dz AS z;
  FOREACH t IN ARRAY ARRAY['z', 'z[]', 'zn', 'zr', 'dz', 'zn[]'] LOOP
    EXECUTE format('DROP TABLE IF EXISTS %I, %I', 'c_' || t, 't_' || t);
    EXECUTE format('CREATE TABLE %I (i int4, pad text, c %s)', 'c_' || t, t);
    EXECUTE format('CREATE TABLE %I (i int4, pad text, c %s)', 't_' || t, t);
    EXECUTE format('CREATE TRIGGER ring BEFORE INSERT ON %I FOR EACH ROW EXECUTE FUNCTION rings()', 't_' || t);
  END LOOP; GRANT SELECT, INSERT ON c_z TO poor; RETURN 1; END$$;
SELECT again();
CREATE TYPE y AS (a int8, b text);
CREATE FUNCTION mk() RETURNS y LANGUAGE plpgsql AS $$BEGIN RETURN NULL; END$$;
CREATE TABLE base (i int4, pad text);
CREATE VIEW c_y AS SELECT i, pad, mk() AS c FROM base;
CREATE TRIGGER ring INSTEAD OF INSERT ON c_y FOR EACH ROW EXECUTE FUNCTION rings();
-- another first field of the same place and the same look, whose bytes an int8 fits, and back
CREATE FUNCTION alt(t text, d text) RETURNS int4 LANGUAGE plpgsql AS $$BEGIN
  EXECUTE format('ALTER TYPE %s DROP ATTRIBUTE a, DROP ATTRIBUTE b, ADD ATTRIBUTE a %s, ADD ATTRIBUTE b text', t, d); RETURN 1; END$$;
-- a statement that alters a type behind its own values
CREATE FUNCTION chg() RETURNS text LANGUAGE plpgsql AS $$BEGIN ALTER TYPE y ALTER ATTRIBUTE a TYPE df; RETURN ''; END$$;
CREATE PROCEDURE does(v y) LANGUAGE plpgsql AS $$BEGIN PERFORM v::text; ALTER TYPE y ALTER ATTRIBUTE a TYPE df; END$$;
CREATE PROCEDURE keeps() LANGUAGE plpgsql AS $$BEGIN INSERT INTO plain VALUES (9, 'kept'); COMMIT; PERFORM 1 / (random() * 0)::int4; END$$;
-- a field that wants more bytes than an int8
CREATE DOMAIN di AS interval;
-- a domain over another type than the one that was learned
CREATE DOMAIN dv AS text;
CREATE TABLE c_w (i int4, w dv[]);
CREATE FUNCTION other(on_ bool) RETURNS int4 LANGUAGE plpgsql AS $$BEGIN UPDATE pg_type SET typbasetype = CASE WHEN on_ THEN 'varchar'::regtype ELSE 'text'::regtype END WHERE oid = 'dv'::regtype; RETURN 1; END$$;
-- many types: m1 .. m205, and types that reach 200 and 201 of them, themselves counted
DO $$BEGIN FOR i IN 1..205 LOOP EXECUTE format('CREATE TYPE m%s AS (a int8)', i); END LOOP;
  EXECUTE 'CREATE TYPE m_200 AS (' || (SELECT string_agg(format('f%s m%s', i, i), ', ') FROM generate_series(1, 199) i) || ')';
  EXECUTE 'CREATE TYPE m_201 AS (' || (SELECT string_agg(format('f%s m%s', i, i), ', ') FROM generate_series(1, 200) i) || ')'; END$$;
CREATE TABLE many200 (c m_200);
CREATE TABLE many201 (c m_201);
CREATE TABLE plain (i int4, t text);
GRANT SELECT, INSERT ON plain TO poor;
