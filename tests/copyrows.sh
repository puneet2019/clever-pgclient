#!/usr/bin/env bash
# Typed rows of COPY against PostgreSQL (tests/copyrows): tests/copyrows.sh BINARY [ROWS] [SEED], inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TYPE mood AS ENUM ('sad', 'ok', 'so "so"');
CREATE TYPE seven AS ENUM ('7');
CREATE DOMAIN posint AS int4 CHECK (VALUE > 0);
CREATE DOMAIN word AS text;
CREATE TABLE rows_a (k int8, i2 int2, i4 int4, i8 int8, o oid, ni numeric, nt numeric, f4 real, f8 double precision, b boolean, t text, v varchar, c char(5), n name, j json, jb jsonb,
  y bytea, u uuid, d date, tm time, ts timestamp, tz timestamptz, iv interval, a2 int2[], a4 int4[], a8 int8[], ta text[], va varchar[], ua uuid[], e mood, ea mood[], dp posint, dw word);
CREATE TABLE rows_b (LIKE rows_a);
CREATE TABLE rows_c (LIKE rows_a);
CREATE TABLE nn (i2 int2, i4 int4, o oid, n numeric);
CREATE TABLE two (x int4, y int4);
CREATE SCHEMA "o.dd"; CREATE TABLE "o.dd"."We""ird t" ("Sel""ect" int4, "from" text);
CREATE TABLE net (i int4, a inet);
CREATE DOMAIN doc AS xml; CREATE DOMAIN docs AS xml[]; CREATE DOMAIN doc2 AS doc;
CREATE TABLE papers (x xml, d doc, xa xml[], da doc[], dd docs, d2 doc2); CREATE TABLE papers_b (LIKE papers);
CREATE TABLE words (n int4, t text);
CREATE TABLE pos (x int4 CHECK (x > 0));
S
tmo 300 "$1" "${2:-1000}" "${3:-1}"
