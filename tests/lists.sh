#!/usr/bin/env bash
# What is inside a value, against PostgreSQL (tests/lists): tests/lists.sh BINARY, inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE many (g int8, a int8[], t text, m int4[]);
INSERT INTO many SELECT g, ARRAY[g, g + 1, g + 2], 'row ' || g, ARRAY[[g, 1], [2, g]] FROM generate_series(1, 5000) g;
CREATE TYPE mood AS ENUM ('sad', 'ok');
CREATE DOMAIN small AS int4 CHECK (VALUE < 1000);
CREATE DOMAIN born AS date;
CREATE DOMAIN word AS text;
CREATE DOMAIN feel AS mood;
CREATE DOMAIN ids AS int8[];
CREATE DOMAIN deep AS small;
CREATE TYPE pt AS (x int4, y int4);
CREATE DOMAIN dpt AS pt;
CREATE TYPE span AS RANGE (subtype = float8);
-- pg_stats has values of the type anyarray
ANALYZE many;
S
tmo 200 "$1"
