# types.pl 1|2: the types of tests/exchange for the first and for the second cluster. The same oid is a type of another kind in each: go() moves the counter of the oids to the place that a type begins at.
#   first the types of the cases, which are d, r, w .. in both; then the matrix: t_T_V is of kind T in both, and the oid that it has in the first cluster is in the second that of v_T_V, a type of kind V (14: nobody's)
use strict; use warnings;
my $w = shift; my $at = 30000; my @tables;
print "CREATE FUNCTION go(want int8) RETURNS void LANGUAGE plpgsql AS \$\$ DECLARE o int8; BEGIN LOOP o := lo_create(0); IF o = want - 1 THEN RETURN; END IF; IF o >= want THEN RAISE 'too far: % %', o, want; END IF; END LOOP; END \$\$;\n";
# the oid of a range is the third that its CREATE TYPE takes (its multirange and one more come first)
sub make { my ($n, $k) = @_; $at += 20; return if $k eq ''; print "SELECT go(", ($k =~ /^RANGE/ ? $at - 2 : $at), ");\n", $k =~ /^ENUM|^RANGE|^\(/ ? "CREATE TYPE $n AS $k;\n" : "CREATE DOMAIN $n AS $k;\n" }
sub both { my ($n, $a, $b) = @_; make($n, $w == 1 ? $a : $b) }
both('d', 'int8', 'float8');
both('r', 'RANGE (subtype = int8, multirange_type_name = mr)', 'RANGE (subtype = float8, multirange_type_name = mr)');
both('g', 'text[]', 'text');
both('same', ('RANGE (subtype = int4)') x 2);
both('dd', ('d') x 2);     # a domain over d
both('rd', ('RANGE (subtype = d)') x 2);    # a range over d
both('e', 'timestamp', 'timestamptz');
both('ee', ('e') x 2);
both('comp', ('(a int4, b d)') x 2);
# domains over domains, as deep as the client writes, and one more: 15 and 16 over a number that is another in each cluster, 15 and 16 over the list of them
both('x1', 'float8', 'int8');
both("x$_", ('x' . ($_ - 1)) x 2) for 2 .. 16;
both('y1', ('x15[]') x 2);
both("y$_", ('y' . ($_ - 1)) x 2) for 2 .. 16;
push @tables, "CREATE TABLE deep (k int8, a y15, b y16, c x16[]);\n";
# a text type; in the second cluster its input function is another than that of text
$at += 20;
print "SELECT go($at);\nSET client_min_messages = error;\nCREATE TYPE w;\n",
  "CREATE FUNCTION win(cstring) RETURNS w LANGUAGE internal IMMUTABLE STRICT AS '", ($w == 1 ? 'textin' : 'byteain'), "';\nCREATE FUNCTION wout(w) RETURNS cstring LANGUAGE internal IMMUTABLE STRICT AS 'textout';\n",
  "CREATE FUNCTION wrecv(internal) RETURNS w LANGUAGE internal STABLE STRICT AS 'textrecv';\nCREATE FUNCTION wsend(w) RETURNS bytea LANGUAGE internal STABLE STRICT AS 'textsend';\n";
$at += 20;
print "SELECT go($at);\nCREATE TYPE w (INPUT = win, OUTPUT = wout, RECEIVE = wrecv, SEND = wsend, LIKE = text);\n";
push @tables, "CREATE TABLE s (k int8, r r, m mr, l d[], g g, w w, same same, n int4);\nCREATE TABLE u (k int8 PRIMARY KEY, same same);\nCREATE TABLE log (k int8, same same);\n",
  "CREATE PROCEDURE pc(v r) LANGUAGE plpgsql AS 'BEGIN INSERT INTO log VALUES (1); COMMIT; INSERT INTO log VALUES (2); END';\n",
  "CREATE PROCEDURE ps(v same) LANGUAGE plpgsql AS 'BEGIN INSERT INTO log VALUES (1, v); COMMIT; RAISE ''after the commit''; END';\n";
my @k = ("ENUM ('open','shut')", 'text', 'int8', 'int4', 'date', 'timestamp', 'timestamptz', 'float8', (map { "RANGE (subtype = $_)" } qw(int8 timestamp timestamptz date float8 int4)), '');
$at = 40000;
for my $t (0 .. 13) { for my $v (0 .. 14) {
  my @p = (["t_${t}_$v", $t], ["v_${t}_$v", $v]);
  make($_->[0], $k[$_->[1]]) for $w == 1 ? @p : reverse @p;
  push @tables, "CREATE TABLE c_${t}_$v (id int8, a t_${t}_$v, l t_${t}_${v}[]);\n";
} }
push @tables, "CREATE TABLE wide (k int8, ", join(", ", map { my $t = $_; map { "a_${t}_$_ t_${t}_$_, l_${t}_$_ t_${t}_${_}[]" } 0 .. 14 } 0 .. 13), ");\n";
print @tables;
