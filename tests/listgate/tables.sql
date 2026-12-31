-- what tests/listgate needs
CREATE TYPE mood AS ENUM ('sad', 'glad');
CREATE TYPE mood2 AS ENUM ('sad', 'glad');
CREATE TABLE g (k int8, f float8[], m mood[], t text, z timestamptz, s text);
