-- what tests/listask needs
SET client_min_messages = warning;
CREATE EXTENSION citext;
CREATE TYPE mood AS ENUM ('sad', 'ok', 'glad');
CREATE TYPE mood2 AS ENUM ('sad', 'ok', 'glad');
CREATE DOMAIN word AS text;
CREATE DOMAIN words AS text[];
CREATE DOMAIN ts AS timestamp;
CREATE DOMAIN tss AS ts[];
CREATE DOMAIN fl AS float8;
CREATE DOMAIN jd AS jsonb;
-- a text type whose input function is its own
CREATE TYPE jt;
CREATE FUNCTION jt_in(cstring) RETURNS jt LANGUAGE internal IMMUTABLE STRICT AS 'json_in';
CREATE FUNCTION jt_out(jt) RETURNS cstring LANGUAGE internal IMMUTABLE STRICT AS 'textout';
CREATE FUNCTION jt_recv(internal) RETURNS jt LANGUAGE internal IMMUTABLE STRICT AS 'textrecv';
CREATE FUNCTION jt_send(jt) RETURNS bytea LANGUAGE internal IMMUTABLE STRICT AS 'textsend';
CREATE TYPE jt (INPUT = jt_in, OUTPUT = jt_out, RECEIVE = jt_recv, SEND = jt_send, LIKE = text);
CREATE TABLE a (k int8, f4 float4[], f8 float8[], ts timestamp[], tz timestamptz[], iv interval[], tx text[], vc varchar[], bp char(5)[], nm name[], js json[], jb jsonb[],
  en mood[], ci citext[], wd word[], wds words, dts ts[], dtss tss, df fl[], djb jd[],
  i2 int2[], i4 int4[], i8 int8[], nu numeric[], bo bool[], by bytea[], uu uuid[], da date[], ti time[], xm xml[], pt point[], mo money[], own jt[], one float8, t1 text);
CREATE TABLE m (k int8, f float8[], t text);
CREATE SEQUENCE ran;
CREATE FUNCTION runs() RETURNS int8 LANGUAGE sql AS $$ SELECT CASE WHEN is_called THEN last_value ELSE 0 END FROM ran $$;
