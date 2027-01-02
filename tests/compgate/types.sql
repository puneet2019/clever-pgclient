-- tests/compgate: the types that change, and a statement that reads its value twice: look(2, ..) waits and takes a new lock in between, so that the server hears of a change behind the first row
SET client_min_messages = warning;
CREATE DOMAIN df AS float8;
CREATE TYPE q AS (a int8, b text);
CREATE TABLE o (g int4, v text);
CREATE TABLE lk1 ();
CREATE TABLE lk2 ();
CREATE FUNCTION look(i int4, w float8) RETURNS int4 LANGUAGE plpgsql AS $$BEGIN PERFORM pg_sleep(w); EXECUTE format('SELECT 1 FROM lk%s', i); RETURN i; END$$;
-- p and what hangs on it, as at first: made anew, since a type has room for 1,600 attributes and the dropped ones count
CREATE FUNCTION afresh() RETURNS void LANGUAGE plpgsql AS $f$BEGIN
  DROP TYPE IF EXISTS nest, pr, p CASCADE;
  CREATE TYPE p AS (a int8, b text);
  CREATE TYPE nest AS (x p, n int4);
  CREATE TYPE pr AS RANGE (subtype = p);
  CREATE FUNCTION dot(x p) RETURNS int8 LANGUAGE plpgsql AS $x$BEGIN RETURN (x).a; END$x$;
  CREATE PROCEDURE putp(x p) LANGUAGE plpgsql AS $x$BEGIN INSERT INTO o VALUES (1, x::text); COMMIT; INSERT INTO o VALUES (look(2, 0.01), x::text); END$x$;
END$f$;
-- both fields dropped and made again, the same by their names and types
CREATE FUNCTION again() RETURNS void LANGUAGE sql AS 'ALTER TYPE p DROP ATTRIBUTE a, DROP ATTRIBUTE b, ADD ATTRIBUTE a int8, ADD ATTRIBUTE b text';
SELECT afresh();
