CREATE EXTENSION hstore;
CREATE TYPE mood AS ENUM ('sad', 'ok');
CREATE DOMAIN word AS text;
CREATE DOMAIN small AS int4 CHECK (VALUE < 1000);
CREATE DOMAIN born AS date;
-- one field for each getter
CREATE TYPE every AS (f00 int2, f01 int4, f02 int8, f03 oid, f04 float4, f05 float8, f06 bool, f07 text, f08 varchar(9), f09 char(4), f10 name, f11 json, f12 jsonb, f13 xml, f14 uuid, f15 date, f16 time, f17 timestamp,
  f18 timestamptz, f19 interval, f20 numeric(9,3), f21 bytea, f22 mood, f23 word, f24 small, f25 born, f26 int8[], f27 text[], f28 int4range, f29 datemultirange, f30 mood[], f31 uuid[]);
CREATE TABLE every_row (n int4 PRIMARY KEY, v every);
INSERT INTO every_row VALUES
 (0, (-7, 70000, 5000000000, 4000000000, 1.5, -0.1, true, 'a "b", (c)', 'x\y', 'ab', 'nm', '{"a": 1}', '{"b": [1, null]}', '<a>1</a>', 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11', '2026-01-02', '23:59:59.999999',
  '2026-01-02 03:04:05.678901', '2026-01-02 03:04:05.678901+02', '1 mon 2 days 03:04:05', 123456.789, '\x00ff', 'ok', 'w', 999, '1999-12-31', '{1,NULL,3}', '{"",NULL,"a,b"}', '[1,5)', '{[2026-01-01,2026-01-05),[2026-02-01,)}', '{ok,NULL}', '{a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11}')),
 (1, (32767, -2147483648, -9223372036854775808, 0, 'NaN', 'Infinity', false, '', '', '', '', 'null', 'null', '', '00000000-0000-0000-0000-000000000000', 'infinity', '00:00', '-infinity', 'infinity', '-1 mon', 'NaN', '', 'sad', '', -1, '4713-01-01 BC', '{}', '{}', 'empty', '{}', '{}', '{}')),
 (2, (NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL));

CREATE TYPE pt AS (x int8, y text);
CREATE DOMAIN dpt AS pt CHECK ((VALUE).x IS DISTINCT FROM 0);
CREATE DOMAIN dpts AS pt[];
CREATE TYPE pr AS RANGE (subtype = pt);
CREATE TYPE bare AS ();
CREATE TYPE boxy AS (a pt, b dpt, c pt[], d dpt[], e pr, f dpts, g bare);
CREATE TYPE crate AS (b boxy, bs boxy[]);
