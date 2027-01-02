-- what tests/ranges needs: a range over each type that a bound can have, and for each a table with a range, a multirange and a list
SET client_min_messages = warning;
CREATE TYPE mood AS ENUM ('sad', 'ok', 'happy');
CREATE DOMAIN dts AS timestamp;
CREATE TYPE pt AS (a int4, b int4);
CREATE TYPE floatrange AS RANGE (subtype = float8);
CREATE TYPE realrange AS RANGE (subtype = float4);
CREATE TYPE textrange AS RANGE (subtype = text);
CREATE TYPE moodrange AS RANGE (subtype = mood);
CREATE TYPE dtsrange AS RANGE (subtype = dts, multirange_type_name = manydts);
CREATE TYPE docrange AS RANGE (subtype = jsonb);
CREATE TYPE ivrange AS RANGE (subtype = interval);
CREATE TYPE timerange AS RANGE (subtype = time);
CREATE TYPE uuidrange AS RANGE (subtype = uuid);
CREATE TYPE byterange AS RANGE (subtype = bytea);
CREATE TYPE boolrange AS RANGE (subtype = bool);
CREATE TYPE smallrange AS RANGE (subtype = int2);
CREATE TYPE oidspan AS RANGE (subtype = oid, multirange_type_name = oidspans);
CREATE DOMAIN wk AS daterange;
CREATE DOMAIN wks AS datemultirange;
-- ranges whose bounds are written by nobody here
CREATE TYPE ptrange AS RANGE (subtype = pt);
CREATE TYPE arrrange AS RANGE (subtype = int4[]);
CREATE TYPE rngrange AS RANGE (subtype = int4range);
CREATE TYPE ct; CREATE FUNCTION ct_in(cstring) RETURNS ct LANGUAGE internal IMMUTABLE STRICT AS 'byteain'; CREATE FUNCTION ct_out(ct) RETURNS cstring LANGUAGE internal IMMUTABLE STRICT AS 'textout';
CREATE FUNCTION ct_recv(internal) RETURNS ct LANGUAGE internal STABLE STRICT AS 'textrecv'; CREATE FUNCTION ct_send(ct) RETURNS bytea LANGUAGE internal STABLE STRICT AS 'textsend';
CREATE TYPE ct (INPUT = ct_in, OUTPUT = ct_out, RECEIVE = ct_recv, SEND = ct_send, LIKE = text, CATEGORY = 'S', COLLATABLE = true);
CREATE FUNCTION ct_lt(ct, ct) RETURNS bool LANGUAGE internal IMMUTABLE STRICT AS 'text_lt';
CREATE FUNCTION ct_le(ct, ct) RETURNS bool LANGUAGE internal IMMUTABLE STRICT AS 'text_le';
CREATE FUNCTION ct_eq(ct, ct) RETURNS bool LANGUAGE internal IMMUTABLE STRICT AS 'texteq';
CREATE FUNCTION ct_ge(ct, ct) RETURNS bool LANGUAGE internal IMMUTABLE STRICT AS 'text_ge';
CREATE FUNCTION ct_gt(ct, ct) RETURNS bool LANGUAGE internal IMMUTABLE STRICT AS 'text_gt';
CREATE FUNCTION ct_cmp(ct, ct) RETURNS int4 LANGUAGE internal IMMUTABLE STRICT AS 'bttextcmp';
CREATE OPERATOR < (LEFTARG = ct, RIGHTARG = ct, FUNCTION = ct_lt);
CREATE OPERATOR <= (LEFTARG = ct, RIGHTARG = ct, FUNCTION = ct_le);
CREATE OPERATOR = (LEFTARG = ct, RIGHTARG = ct, FUNCTION = ct_eq);
CREATE OPERATOR >= (LEFTARG = ct, RIGHTARG = ct, FUNCTION = ct_ge);
CREATE OPERATOR > (LEFTARG = ct, RIGHTARG = ct, FUNCTION = ct_gt);
CREATE OPERATOR CLASS ct_ops DEFAULT FOR TYPE ct USING btree AS OPERATOR 1 <, OPERATOR 2 <=, OPERATOR 3 =, OPERATOR 4 >=, OPERATOR 5 >, FUNCTION 1 ct_cmp(ct, ct);
CREATE TYPE ctrange AS RANGE (subtype = ct);
DO $$
DECLARE x record;
BEGIN
  FOR x IN SELECT * FROM (VALUES ('int4range', 'int4multirange'), ('int8range', 'int8multirange'), ('numrange', 'nummultirange'), ('daterange', 'datemultirange'), ('tsrange', 'tsmultirange'),
    ('tstzrange', 'tstzmultirange'), ('floatrange', 'floatmultirange'), ('textrange', 'textmultirange'), ('moodrange', 'moodmultirange'), ('dtsrange', 'manydts'), ('docrange', 'docmultirange'),
    ('ivrange', 'ivmultirange'), ('timerange', 'timemultirange'), ('uuidrange', 'uuidmultirange'), ('byterange', 'bytemultirange'), ('realrange', 'realmultirange'), ('wk', 'wks'), ('boolrange', 'boolmultirange'),
    ('smallrange', 'smallmultirange')) v(r, m) LOOP
    EXECUTE format('CREATE TABLE t_%s (k int8, r %s, m %s, a %s[])', x.r, x.r, x.m, x.r);
  END LOOP;
END $$;
CREATE TABLE z (k int8, r int4range, r8 int8range, m int4multirange, a int4range[], w wk, ws wks, t text, v varchar(5), v9 varchar(99), i int4, f float8[], ma int4multirange[], pr ptrange, ar arrrange, rr rngrange, cr ctrange, cm ctmultirange, ca ctrange[], tz tstzrange, tzt text, sr smallrange, i4 int4[]);
-- a column whose type changes
CREATE TABLE g (k int8, r tsrange, m tsmultirange, n int8range);
