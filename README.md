# clever-pgclient

A PostgreSQL client for CleverLang 0.5.0 or later (package `pgclient`) on [clever-pgwire](https://github.com/puneet2019/clever-pgwire)
(the protocol) and [clever-sasl](https://github.com/puneet2019/clever-sasl) (SCRAM-SHA-256, with
[clever-kdf](https://github.com/puneet2019/clever-kdf) under it). It opens the socket, keeps the time and decides
the policy: one flight for each query, rows read where they were received, a failure that stays until the program
has looked at it, a time limit on every wait for the server (the look-up of a host name is the system's and has none), a statement
that the limit strikes is cancelled and the connection stays, a handle that another task cancels with, notices, LISTEN/NOTIFY, and a pool.

**On CleverLang 0.5.0, always build with `CLEVER_ENGINE=lean`.** This holds for every program that uses this package:

```sh
CLEVER_ENGINE=lean clever build -o out
```

The default engine of 0.5.0 is another one, `native`, and `clever build` and `clever run` take it without saying so. This package does not work with it. What we saw:

- A program built with `--release` cannot connect: "this version cannot encrypt: say plaintext()", although it says `plaintext()`.
- After a suspended connect (`pgConnectAsync`, `takeAsync`) the first statement fails: "pgwire refused to queue the statement".

That is only what we saw. Do not trust any result of such a build. All tests of this package ran with `lean`, and its own scripts (`tools/clever.sh`) choose it unless you set `CLEVER_ENGINE` yourself.

**`clever gate` of a program that uses this package needs a budget on 0.5.0.** Without it, the search for a proof of a law of the standard library takes all memory (this package uses `DateTime`, which asks for that law):

```sh
CLEVER_ENGINE=lean CLEVER_SIMP_BUDGET=15 clever gate main.clvr
```

For the first program below, the gate without the budget was killed after a minute with a limit of 6 GB. With the budget, and one Lean at a time (next paragraph), it ended after 3 minutes and exited with 4: `prove` says that 55 of 127 laws are not proven, among other refusals. 14 of the 55 are open only because of the budget. They are proven elsewhere: [docs/DESIGN.md](docs/DESIGN.md), "The gate".

**Let one Lean run at a time.** The compiler gives the model of the whole program to Lean twice at the same moment, once as it is and once without its proofs, and then compares the two. Both together need more than 7 GB: with that limit one of them was killed, and how much would be enough we have not seen. In the directory of that program (`p1/`, see "Use it"):

```sh
export CLEVER_LEAN=$(perl ../tools/onelean.pl out/onelean)
CLEVER_ENGINE=lean CLEVER_SIMP_BUDGET=15 clever gate main.clvr
```

The gate then took 3.8 GB. Give it 5 GB: with a limit of 4 GB it ran to its end only with its temporary files on the disk. Where `/tmp` is in memory (a `tmpfs`, as in many containers) they count as well, 0.4 GB, and with 4 GB Lean was killed; `prove` then says that the prover did not run. `export TMPDIR=` with a directory on the disk avoids that. **Nothing of what is checked changes**, only that the two runs of Lean follow one another: `tools/onelean.pl` takes a lock and becomes the Lean of your toolchain, with the same arguments. For this package's own gate the receipts of both ways were the same byte for byte, as long as the two fitted into 7 GB (an earlier version). It needs Perl, and the Lean that `lean-toolchain` names in elan's toolchains, or else `CLEVER_LEAN` set to another one before.

**What it cannot do yet**

- **No encryption.** `pgConnect` refuses without `plaintext()`, and `db.encrypted()` is always false. SCRAM does not send the
  password, but whoever can read the traffic can try guesses against it offline, and sees every query and every row. Use it on
  a loopback interface or a network you trust. There is no `prefer` mode and no fallback; passwords in clear and MD5 are not offered at all.
- **COPY** into a table, with rows of typed values or with the program's own text, CSV or binary ("Load many rows with COPY"), and out of one, as the bytes that the server sends ("Write a table or a query out with COPY").
- **A small set of types.** Whole numbers, floats, booleans, text, bytea, `uuid`, `date`, `time`, `timestamp`, `timestamptz` and `interval` go in and out as values, and `numeric` is
  read as an exact value and sent as its text. Lists of any of these go both ways, and so do ranges and multiranges ("Lists of any type, and records", "Ranges and multiranges"); records (`ROW(..)`) are read, and composite types of your own are read, and sent as parameters and in the rows of `copyRows` ("Composite types as parameters", "Composites in a row").

Version 0.1.0 is new code. Its tests and proofs are described in [docs/DESIGN.md](docs/DESIGN.md); nobody outside the project has audited it yet.

## Use it

The package takes its dependencies from `../deps/`: clever-pgwire, clever-sasl and clever-kdf (all 0.1.0) must sit in a directory `deps` beside this checkout, as `deps/pgwire`, `deps/sasl` and `deps/kdf`.
clever-sasl's `clever.toml` names clever-kdf as `../deps/kdf`, which seen from `deps/sasl` is `deps/deps/kdf`: the link `deps/deps` makes that path work. In a new directory:

```sh
git clone https://github.com/puneet2019/clever-pgclient
mkdir deps
git clone https://github.com/puneet2019/clever-pgwire deps/pgwire
git clone https://github.com/puneet2019/clever-sasl deps/sasl
git clone https://github.com/puneet2019/clever-kdf deps/kdf
ln -s . deps/deps
```

Then a program of your own lists this package in its `clever.toml`; here, a directory `p1/` in the checkout `clever-pgclient`, with the first program below as `p1/main.clvr` (the package name in both files must be the same). In `p1/`, `clever lock --accept` records the surface of the program and its dependencies (read it first with `clever lock`), and `CLEVER_ENGINE=lean clever build -o out` makes `out/p1`. **Do not leave `CLEVER_ENGINE=lean` out** (why: at the top of this file). Here the build without it stops, for the default engine finds no dependency outside the working directory (`..`). Where your program lies above this package it does not stop, and the program it makes does not work.

```toml
[package]
name = "p1"

[deps]
pgclient = { path = ".." }

[[bin]]
name = "p1"
entry = "main.clvr"
```

The programs below are compiled and run
by `tests/programs.sh` against PostgreSQL 17, and what they print is what is written under them. They need a server with the role `app`
(password in `PGPASSWORD`) and the database `shop`.

## Connect, read rows

`pgWith` connects, runs the block and closes. The options say how: `plaintext()` (required), `scram()` or `trust()`, `database(..)`, `port(..)`, `timeout(ms)` for each query (30 s unless told otherwise), `connectTimeout(ms)` (10 s), `cancelGrace(ms)`, `maxMessage(..)`, `set(name, value)` for a setting sent with the first message, and `statementCache(n)`. `client_encoding` is always UTF8. `db.setTimeout(ms)` changes the limit of the connection and `db.timeoutOnce(ms)` that of the next call that starts something; `NO_LIMIT` means none.

A program that does not look at the result of `pgWith()` or `close()` ends without a word; nothing in the language makes a program ask.
In the program, `row.ok()` is asked before a value leaves for the screen or a file.

<!-- program: 1 -->
```clever
package p1

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val p = params().int8(100i64)
    db.each(n, c, b"SELECT id, name, email FROM users WHERE id > $1 ORDER BY id", p) { row ->
      val id = row.int8(0u64)
      val name = row.text(1u64)
      val email = row.textOrNull(2u64) ?: "(none)"
      if (row.ok()) { out.println("$id $name $email") }
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
101 ada ada@example.org
102 grace (none)
103 linus linus@example.org
```

Reading works by one result at a time: `db.query(..)`, then `while (db.next(..)) { db.int8(0u64) }`, or `each` with a block. Nothing is copied
unless a getter returns a `String` or `Bytes`. Any other call before `next()` has returned false is `Busy`; `skip()` leaves a result early.
Success is the server's ReadyForQuery, nothing earlier.

`one` is for exactly one row (none or two is `Fail.Count`); `maybe` is for at most one: false with `ok()` true means there is none.

<!-- program: 2 -->
```clever
package p2

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    if (db.one(n, c, b"SELECT count(*) FROM accounts", params())) {
      val count = db.int8(0u64)
      if (db.ok()) { out.println("$count accounts") }
    }
    if (db.maybe(n, c, b"SELECT balance FROM accounts WHERE id = $1", params().int8(7i64))) {
      val b = db.int8(0u64)
      if (db.ok()) { out.println("account 7 has $b") }
    } else if (db.ok()) {
      out.println("no account 7")
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
10 accounts
account 7 has 100
```

**Values.** `int4()` reads int2 and int4; `int8()` reads int2, int4, int8 and **oid** (0 to 4,294,967,295). `int8(c)` is for a value that must be
there (NULL is `Fail.Decode`), `int8OrNull(c)` for one that may be NULL; the other getters have the same two forms. `text()` takes text, varchar, char,
name, json, jsonb and xml, and also `uuid`, `date`, `timestamp`, `timestamptz` (written in UTC, as `+00`), `numeric`, `time` and `interval` from their binary forms (a value outside the server's range is `Fail.Decode`); any other type
is refused and the message proposes `::text`. In parameters, whole numbers go in binary with their type; text and floats go as text with the type left open (a float
as the shortest digits that read back to the same bits). The type that the server describes for a float must be `float4`, `float8` or `numeric`: a float for a place that the server
leaves open (`$1 < $2` with two floats), for a `bytea`, `name` or `text` column, a domain, and for an integer place (`int2`, `int4`, `int8`: `count(*) / $1` with 2.0 would be a division of
whole numbers, 3 for 7 rows, since the digits `2` are an integer there) fails with `Fail.Untyped` and names the cast: write `$1::float8` in the SQL. An INSERT of `float8(3.0)` into an integer column
is refused for the same reason (as one of 3.5 always was): give a whole number parameter, or write `$1::float8`, and then the server rounds in silence (2.5 is stored as 2). The NULL of a float goes open as its value goes and is not checked, except that it
is `Fail.Untyped` for a place that is an array (`af = af || $1` would take it for a NULL list and append nothing; write the cast of its elements' type, `$1::float8` for a `float8[]`, which appends a NULL element; another one converts the elements that are there). What a float NULL does,
its value always did: `$1 IS NULL OR x > $1`, `concat($1)`, `to_json($1)` and the like need the cast (the column's own type, below), and `coalesce($1, 1) / 2` is a division of whole numbers.
A float beside a `real` column is compared as `real` (its type is left open and takes the column's). A number given with `text()` takes the type of its place in the same way: use `int8()` or `numeric()` for a number.

**A cast behind a parameter must be the type of the column**: `$1::float8` beside double precision, `$1::numeric` beside `numeric`, `$1::numeric::money` beside `money`, `$1::float4` beside `real`, and the same with `[]` for a list. The server converts many others without an error, and the value can change: a double precision
value becomes a `numeric` of 15 digits (0.30000000000000004 is stored as 0.3), 0.1 in double precision is not equal to the 0.1 of a `real` column, and a whole number column rounds. A value of the other kind of timestamp is converted by the program and not by a cast, since
the server goes by the zone of the session; for one value, `$1::timestamp AT TIME ZONE 'UTC'` says the zone. In a text column a timestamp and an interval are stored in the style of the session (`DateStyle`, `IntervalStyle`).

**uuid.** `uuid(c)` and `uuidOrNull(c)` give a `PgUuid` (two numbers, the first and the last eight bytes; `==` and `<` are those of the bytes, which is the order the
server gives uuids) from a column of the type `uuid` and from nothing else: a text column that holds a uuid is read by `text()`, and `pgUuid(text)` makes the value
(`null` unless the text is exactly 36 characters, hex digits of either case and hyphens after 8, 12, 16 and 20 digits: no braces, no spaces). `value.text()` is the
server's own text, in lower case. `params().uuid(v)` sends the value in binary with its type declared (`uuid(null)` is NULL of that type). The type is declared because
the program's value has it: `uuid = $1` is right, and a uuid against a `text` or `varchar` value is the server's own error (`operator does not exist: text = uuid`);
write `$1::text` there. A text parameter against a uuid column still works as before (its type is left open).

**Lists.** `int8Array(c)`, `textArray(c)` and `uuidArray(c)` give a `Buf<I64>`, `Buf<String>` or `Buf<PgUuid>`: `int8Array` reads `int2[]`, `int4[]` and `int8[]`,
`textArray` reads `text[]`, `varchar[]`, `char[]` and `name[]`. A NULL list and a NULL element are `Fail.Decode` (the message names the `OrNull` form); `int8ArrayOrNull(c)`,
`textArrayOrNull(c)` and `uuidArrayOrNull(c)` give `Buf<I64?>?`, `Buf<String?>?` and `Buf<PgUuid?>?`: null for a NULL list, a null in the list for a NULL element. Only one
dimension with the lower bound 1 is read (the empty list too); another dimension count or lower bound is `Fail.Decode` and says so, as does the array of an enum or a
domain (write `::text[]` in the SQL) or of any other type: `list`, below, reads those. The count in the message is the server's word: it is checked against the bytes before anything is made.

In parameters, `params().int8Array(list)` and `params().uuidArray(list)` go in binary with their type declared (`int8[]`, `uuid[]`): `id = ANY($1)` and `id <> ALL($1)` work
against `int4`, `int8` and `uuid` columns, an empty list finds nothing in `= ANY` and everything in `<> ALL`. A NULL list, a list with a NULL element and lists of
other types go with `list` (below); of text, write them in the SQL (`NULL::text[]`, `ARRAY['a', NULL]`), or send a NULL list with `textOrNull(null)`. `params().textArray(list)` goes as the array literal with its type left open,
every element in double quotes (the server's own text is the oracle: strings of quotes, backslashes, braces, commas, spaces, NULL and control characters come back unchanged), so that
`= ANY($1)` works against text, enum, citext and uuid columns alike; an element with a zero byte is `Fail.Config`, nothing is sent. The statement is the same for a list of any length, so
the statement cache hits.

For an `int4` column that is read without an index write `= ANY($1::int4[])`, or keep the ids in `int8`: the server hashes a list only when the column and the list have the same type. `int8Array`
against an `int4` column is searched one by one for each row, which is no cost where an index serves the column and a great one where the table is read whole: over a table of a million rows without an
index, a list of 1,000 ids took 1.8 s against an `int4` column and 38 ms against an `int8` column or with the cast, and a list of 100,000 took 176 s against 54 ms (measured on PostgreSQL 17.12,
`EXPLAIN ANALYZE`); with an index there is no difference (0.2 ms and 16 ms).

A list is checked against the type that the server describes for its place: a list for a place that is no array (`tx = $1` with `ANY` forgotten, `SET tx = $1`) is
`Fail.Untyped`. Write `unnest($1::text[])` and `cardinality($1::text[])`, since the server cannot guess the type of a bare `$1` there. A list for a place of a type of your own that is over text
(a domain, `citext`) is not noticed until `learnTypes()` has been called (see Types of your own): it is stored as the text of the list in `= $1`, INSERT and SET; write `= ANY($1)`.

Memory: a list takes heap by its elements, not by the bytes of the message: measured, 3,000,000 empty strings (a 12 MB message) need a heap between 64 and 128 MiB (about 40 bytes each),
1,000,000 ids fit 64 MiB and not 32 MiB; give `main` `@limits(heap = ..)` for the longest list it reads. `maxMessage` bounds the message, 16 MiB by default.

**Lists of any type, and records.** `list` reads a list of anything that has a getter. The block gets one element at a time, as column 0 of a small row, and gives what goes into the `Buf`:

```clever
val days: Buf<PgDate> = db.list(0u64) { e -> e.date(0u64) }
```

**Write the type of the result**, as here: the compiler cannot find it by itself (`cannot infer PgT`). `inside` opens a whole value at once: the fields of a record, or the elements of a list, are the columns of the row that
the block gets, and its result is that of the block. Both work on a row and on `db`, and one in the other, so a query can bring an order with its lines:

<!-- program: 19 -->
```clever
package p19

import pgclient.*

data Line(val item: String, val price: String, val sizes: Buf<I64>)

const ORDERS: Bytes =
  b"SELECT o.id, array_agg(ROW(l.item, l.price, l.sizes) ORDER BY l.item) FROM (VALUES (1::int8), (2)) o(id) JOIN (VALUES (1::int8, 'coat', 80.50, ARRAY[48, 50]), (1, 'hat', NULL, '{}'), (2, 'shoe', 59.90, ARRAY[42])) l(id, item, price, sizes) ON l.id = o.id GROUP BY o.id ORDER BY o.id"

fun line(e: &mut Row): Line =
  e.inside(0u64) { p ->
    Line(p.text(0u64), p.textOrNull(1u64) ?: "no price", p.list(2u64) { s -> s.int8(0u64) })
  }

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.each(n, c, ORDERS, params()) { row ->
      val id = row.int8(0u64)
      val lines: Buf<Line> = row.list(1u64) { e -> line(e) }
      if (row.ok()) {
        out.println("order $id")
        for (l in lines) { out.println("  ${l.item}, ${l.price}, ${l.sizes.len} sizes") }
      }
    }
    // a list with two dimensions is a list of lists
    if (db.one(n, c, b"SELECT ARRAY[[1, 2, 3], [4, 5, 6]]", params())) {
      val lines: Buf<Buf<I64>> = db.list(0u64) { e -> e.list(0u64) { x -> x.int8(0u64) } }
      if (db.ok()) { out.println("${lines.len} lines, the last ends with ${lines[1u64][2u64]}") }
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
order 1
  coat, 80.50, 2 sizes
  hat, no price, 0 sizes
order 2
  shoe, 59.90, 1 sizes
2 lines, the last ends with 6
```

- **What the block cannot do.** Six things do not compile: using `db` in it, or the row that `list` or `inside` was called on, since both are lent to the block (read what you need before); `return`; calling a `partial fun`, one that has a
  `while` without a measure; a function that calls itself through the block (a tree in lists of records): write one function for each depth; and a block that gives nothing, `inside(0u64) { p -> out.println(..) }`: let it give something, `true` say.
- **NULL.** An element is read like a column: `e.int8(0u64)` for one that must be there, `e.int8OrNull(0u64)` for one that may be NULL. `listOrNull(c)` and `insideOrNull(c)` give null for a value that is NULL as a whole.
- **What does not fit** is `Fail.Decode` as everywhere, and the message says where: `in element 1 of column 0: int8: column 0 is NULL; use int8OrNull ..`. `list` then gives an empty `Buf`, never a part of the list. The block of
  `inside` runs once in every case, behind a misfit with a row without columns: ask `row.ok()` or `db.ok()` before the result leaves. A misfit in a copy of the element (`e.share()`) is known to `db.ok()` only, and `list` then does not come back empty.
- **`columns()`** is the number of columns of a row, inside a value too. The fields of a record have no names, only places; `column(name)` is refused there.
- **Dimensions.** PostgreSQL does not keep the first index of a list at 1: `'[0:2]={1,2,3}'` begins at 0. `list` refuses such a list; `c[:]` in the SQL gives all its elements counted from 1. `inside` takes it as it is, with the first element as column 0, and `dims(c)` says for each dimension
  its `count` and the index of its `first` element.
- **What it reads.** Lists of the built-in types and records with any fields, down to the getters above; `text()` also reads a literal without a type, which has none in a record: `ROW('a', 1)`. For composite types, for lists of enums, of domains and of text types like `citext`, and for a domain inside a record, call `learnTypes()` once.
  Every other shape is refused and the message names the way: a range is read with `range`, below; `anyarray` (`pg_stats`): `::text`; an `int2vector` (`pg_index.indkey`): `(c::int2[])[:]`, a list.
- **Composite types of your own** (`CREATE TYPE pt AS (a int8, b text)`) are read as records are, once `learnTypes()` was called: `db.inside(0u64) { p -> Point(p.int8(0u64), p.text(1u64)) }` for a `pt`, `db.list(0u64) { e -> e.inside(0u64) { p -> .. } }` for a `pt[]`, and so inside each other, over a domain and as the bounds
  of a range. The fields come in the order of the type, by their place; a dropped one is not counted, and `columns()` says how many there are. Each value carries the types of its fields, so a type that was altered since `learnTypes()` is read as it is now, and a getter that no longer fits is a misfit.
  **The row of a table** is a type of its own that `learnTypes()` leaves out: write `SELECT ROW(t.*) FROM t`, a record.
  A session that stood before the type was altered can go on with what it has kept, and then `(c).a` is NULL without an error: see "After an `ALTER TYPE`" under [The statement cache](#the-statement-cache-and-poolers).
- **Composites as parameters** are below. As text they go too, without `learnTypes()` and without a check: `$1::text::pt` with `text("(1,\"a, b\")")`, and `$1::text[]::pt[]` with `textArray` ("After an `ALTER TYPE`" under [The statement cache](#the-statement-cache-and-poolers) is for these as well). A column of such a type in a COPY is loaded with `copyFrom`.
- **Cost.** The block reads the element where it was received. Only `list` over more than one dimension, and `inside` over lines, copy. A million ids fit a heap of 64 MiB, as with `int8Array`.

**Lists of any type as parameters.** `list` sends a `Buf` of any value that `params()` takes. The block gets an empty `Params` and one element, and gives back the `Params` with exactly one value:

```clever
val p = params().list(days) { p, x -> p.date(x) }        // WHERE day = ANY($1)
```

Records are sent field by field, one list for each column, and the server puts them together again with `unnest`:

<!-- program: 20 -->
```clever
package p20

import pgclient.*

data Sale(val item: I64, val day: PgDate, val price: String)

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val first = pgDate(2026i64, 1u8, 2u8) ?: PgDate(0i32)
  var sales = Buf<Sale>()
  sales.push(Sale(7i64, first, "80.50"))
  sales.push(Sale(9i64, PgDate(first.days + 1i32), "59.90"))
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val p = params()
      .list(sales) { p, s -> p.int8(s?.item) }
      .list(sales) { p, s -> p.date(s?.day) }
      .list(sales) { p, s -> if (s == null) { p.numericOrNull(null) } else { p.numeric(s.price) } }
    if (db.one(n, c, b"SELECT count(*), sum(price), max(day) FROM unnest($1, $2, $3) s(item, day, price)", p)) {
      out.println("${db.int8(0u64)} sales, ${db.text(1u64)} in all, the last on ${db.text(2u64)}")
    }
    // an empty list is a list of its type: here it means "no filter"
    val days = Buf<PgDate>()
    if (db.one(n, c, b"SELECT count(*) FROM (VALUES ('2026-01-02'::date), ('2026-01-03')) v(day) WHERE cardinality($1) = 0 OR day = ANY($1)", params().list(days) { p, x -> p.date(x) })) {
      out.println("${db.int8(0u64)} without a filter")
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
2 sales, 140.40 in all, the last on 2026-01-03
2 without a filter
```

- **The block is called once more than there are elements, the first time with null**, so it must not count or write anything. The client learns the type of the list from that call, since an empty list has no element that could say it; the value that the block gives there is not sent.
  For null it must give one value, of the same type as for an element: `{ p, x -> if (x == null) { p.int4(null) } else { p.int8(x) } }` is refused. That is asked of every list, so a mistake shows with the first list and not with the first empty one. That is why the element is nullable: `s?.item` for a number, a date or another small value in a record, and `if (s == null) .. else ..`, as above, for a field that is a
  `String`, `Bytes` or a `Buf`: with `?.` the compiler refuses such a field, `cannot move field price out of its record`.
- **NULL.** For a `Buf<I64?>` write `p.int8(x ?: null)`. `listOrNull(v) { .. }` takes a `Buf` that may be null and sends null as a NULL list, with its type: `$1 IS NULL OR id = ANY($1)` works.
- **Dimensions.** A list in the block is a line: `list(lines) { p, l -> p.listOrNull(l) { q, x -> q.int8(x) } }` sends a `Buf<Buf<I64>>`. All lines must have the same length, and there are at most six dimensions. `listFrom(0i64, v) { .. }` sends a list whose first index
  is not 1. The rows of `copyRows` have the same three functions, by the same rules and for more types: "Lists in a row", below.
- **Numbers keep the type that the block gives them.** `numeric[]` for an `int4[]` column is rounded by the server in silence (2.5 is stored as 3), and `int8[]` for a `float8[]` column loses the digits that a float does not hold (9007199254740993 is stored as 9007199254740992),
  both as with the single values. A number in a list is written with digits, a point and an exponent, or as `NaN`, `inf` and `Infinity`; the server's other spellings (`1_000`, `0x1F`, blanks around it) are refused in a list, and the message says which element it is. For the speed of `= ANY` give the ids the type of
  the column (`p.int4(x)` for an `int4` column, see above).
- **Lists of `float4`, `float8`, `timestamp`, `timestamptz`, `interval` and `text` are written for their place**, so the client first asks the server what the place is: one more round trip before the statement, with nothing run by it. The lists of `int8`, `int4`, `bool`, `date`, `time`, `uuid`, `bytea` and `numeric` are sent at once.
  The question goes before the first statement of a batch or a pipeline. So a series that makes the table, the type or the function for its own list, or that ends a failed transaction in front of it, is refused or fails at that place: send that statement in a call of its own first.
  A statement in the statement cache knows its types and asks no more, unless a value does not fit them ([The statement cache](#the-statement-cache-and-poolers)). A batch or a pipeline asks for all its statements together, 64 different ones at a time. `db.typeQuestions()` counts these round trips. The time limit is one for both, and a cancel in between ends the call.
- **Such an element must fit as it does in a row of `copyRows`**: `float8` for a `float8[]`, not for a `float4[]`, an `int4[]` or a `numeric[]`; `timestamp` for a `timestamp[]`, not for a `timestamptz[]`; `text` for lists of `text`, `varchar`, `char(n)`, `name`, `json` and `jsonb`. After `learnTypes()` text goes into lists of enums, `citext` and domains over text too,
  and the others into lists of domains over their type. Everything else is `Fail.Untyped`: nothing has run, `mayHaveRun` is false, a transaction stays open and good, and the message names the place and the way. For a list whose type is not written here give the texts to `textArray`, with the cast of the column's own type behind the parameter; an infinite interval goes that way too.
- **Where the place does not say a type**, as in `SELECT $1` or for a function that exists for several types, the server takes text: write the cast of the column's own type, `$1::timestamptz[]`.
- **A list that does not fit, in a batch or a pipeline.** A batch is refused whole, and none of its statements is sent. In a pipeline that statement fails at its place and the others run; in a transaction, or when one of the statements begins one, the whole pipeline is refused, and none is sent. The message names the statement.

**Ranges and multiranges.** `PgRange` has the two bounds, `lower` and `upper`, whether each belongs to the range, `lowerIn` and `upperIn`, and `empty`. A bound that is `null` is no bound. `range` reads and sends one; as in `list`, the block gets one bound and reads or gives it. A multirange is a list of ranges.

<!-- program: 22 -->
```clever
package p22

import pgclient.*

fun day(d: &PgDate?): String {
  val o = d.share()
  if (o == null) { return "no bound" }
  val v = o
  v.text()
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"CREATE TEMP TABLE stay (room int8, days daterange, guests int8range)", params())
    val put: Bytes = b"INSERT INTO stay VALUES ($1, $2, $3)"
    // two values that may be null: who has not said when he leaves has no upper bound
    val from: PgDate? = pgDate(2026i64, 1u8, 2u8)
    val to: PgDate? = null
    val open = pgRange(from, to)
    db.exec(n, c, put, params().int8(1i64).range(open) { p, x -> p.date(x) }.range(pgRange<I64>(1i64, null)) { p, x -> p.int8(x) })
    val week = pgRange(from, pgDate(2026i64, 1u8, 8u8)).closed()
    db.exec(n, c, put, params().int8(2i64).range(week) { p, x -> p.date(x) }.range(pgEmpty<I64>()) { p, x -> p.int8(x) })
    db.each(n, c, b"SELECT room, days, guests FROM stay ORDER BY room", params()) { row ->
      val room = row.int8(0u64)
      val days: PgRange<PgDate> = row.range(1u64) { e -> e.date(0u64) }
      val guests: PgRange<I64> = row.range(2u64) { e -> e.int8(0u64) }
      if (row.ok()) { out.println("room $room: ${day(days.lower)} to ${day(days.upper)}, upperIn ${days.upperIn}, guests empty ${guests.empty}") }
    }
    // a multirange is a list of ranges, and as a parameter too
    var free = Buf<PgRange<I64>>()
    free.push(pgRange<I64>(1i64, 3i64))
    free.push(pgRange<I64>(3i64, 5i64))
    free.push(pgRange<I64>(8i64, null))
    if (db.one(n, c, b"SELECT $1::int8multirange", params().list(free) { p, r -> p.rangeOrNull(r) { q, x -> q.int8(x) } })) {
      val got: Buf<PgRange<I64>> = db.list(0u64) { e -> e.range(0u64) { q -> q.int8(0u64) } }
      if (db.ok()) { out.println("${free.len} ranges sent, ${got.len} came back") }
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
room 1: 2026-01-02 to no bound, upperIn false, guests empty false
room 2: 2026-01-02 to 2026-01-09, upperIn false, guests empty true
3 ranges sent, 2 came back
```

- **Making one.** `pgRange(a, b)` is `[a,b)`, as PostgreSQL makes them; `.closed()` makes `[a,b]` of it; `pgEmpty<I64>()` is the range that holds nothing. The type stands in the brackets, `pgRange<I64>(1i64, null)`, unless both values are nullable ones. The other forms: `PgRange<I64>(1i64, 5i64, false, true, false)` is `(1,5]`. An empty range with a bound is refused when it is sent.
- **No bound is not the same as an infinite one.** `[2026-01-01,)` has no upper bound: `upper` is null. `[2026-01-01,infinity]` has one, the date `pgDateInfinity()`.
- **What comes back is not always what was sent.** Ranges of whole numbers and of dates have one form in the server, `[a,b)`: `[1,5]` is read as `[1,6)`, `(1,5]` as `[2,6)`; ranges of `numeric` and of timestamps keep theirs. `[3,3)` is empty in every type. A multirange drops its empty parts and joins those that touch or overlap. So compare ranges in the SQL, with `=`, `&&` or `@>`, and not field by field.
- **NULL.** `rangeOrNull` reads and sends a range that may be NULL. As a parameter, the null of `rangeOrNull`, and that of `listOrNull` with `range` or `rangeOrNull` in its block, go to every range and multirange, and to domains over them; in a row of `copyRows` the column says which of the two calls it takes, for null as well. In the block of `list` write `rangeOrNull(r)`, since the element there is nullable. A list of ranges can have NULL elements; the parts of a multirange cannot be NULL.
- **The block is called with null first**, as in `list`, then for each bound that is there. It gives exactly one value each time, of one type, and never NULL for a bound.
- **The bounds must have the type of the place's bounds.** As a parameter `int8` for an `int4range` is `Fail.Untyped`, and the message names `int4()`; only `int2` and `oid`, which have no function of their own, take both, and a number that does not fit is `Fail.Config`; in a row of `copyRows` a whole number goes into bounds of every width that holds it, as for lists and single values.
- **A range is always written for its place**, so the client asks the server for the type first, as for the lists of floats above: one round trip more, none for a statement in the statement cache. Where the place does not say a type, write the cast of the column's own type: `11 <@ $1` alone is the server's error 42725, `11 <@ $1::int4range` works; `r && $1`, `r @> $1` and `r = $1` need none.
- **What the server refuses.** A lower bound above the upper one is its error 22000. `[1,2147483647]` for an `int4range` is 22003, since its form `[1,2147483648)` does not fit.
- **Ranges of your own** (`CREATE TYPE .. AS RANGE`), their multiranges, and lists of domains over ranges are known after `learnTypes()`; the built-in ones need no call. Bounds that are `int2` or `oid` are read with `int8()` and written with `int4()` or `int8()`. A range whose bounds are a list or a range is read and not sent, and so is a list of multiranges; one whose bounds are a composite is read, with `inside` in the block, and sent, with `composite` in it. To send one of these give its text to `text()`, or the texts to `textArray()`, with the cast of the column's own type behind the parameter.
- **A place that changes its type meanwhile** is an error of the server and never another value. One change is none: a column that became `text` or `varchar` takes the range by assignment, as it takes a number there, and stores the text that the server makes of it in the `DateStyle` and `TimeZone` of the session. For a `varchar(n)` that is too short that is the server's error 22001; no text is cut.
- **Cost.** An element is a `Params` of its own: about 660 instructions for an `int8`, where `int8Array` takes 34. For very long lists of ids use `int8Array`.
- **What is refused before anything is sent** is `Fail.Config`: a block that gives no value, two values, or values of different types, and lines of different lengths, for an empty list as for a full one.

**Composite types as parameters.** After `learnTypes()` a value of a type of your own (`CREATE TYPE pt AS (a int8, b text)`) goes with one call for each field, in the order of the type:

```clever
p.composite { q -> q.int8(7i64).text("seven") }                       // $1 of the type pt
p.compositeOrNull(maybe) { q, v -> q.int8(v.a).text(v.b) }            // null sends NULL
p.compositeList(points) { q, v -> q.int8(v.a).text(v.b) }             // a pt[]
p.composite { q -> q.composite { r -> r.int8(1i64).text("x") }.int4(2i32) }   // a pt inside another type
```

- **The place says the type**, as for lists and ranges: a column, or a cast (`$1::pt`). **Without the statement cache, which is the default, the client asks for it at every use: one round trip more for a single call, and one for all statements of a batch or a pipeline.** With `statementCache(n)` it asks at the first two uses, or at `prepare()`, and then remembers the types; the text goes along each time all the same, since the server never keeps such a statement under a name. A place of the type `record` does not say what its fields are (`WHERE c = $1` is one): write `$1::pt`.
- **A column that changes its type behind a remembered one** is an error of the server and never another value: outside a transaction a single call then asks and is sent once more by itself, and a batch, a pipeline or a call in a transaction fails once, with nothing stored, and asks at its next use. One change is none, as for ranges: a column that became `text`, `varchar`, `char` or `name` takes the value by the server's assignment cast, and stores the text that the server makes of it, `(7,xy)`. Only `name` cuts it, at 63 bytes.
  Without the cache the client asks, and refuses such a column.
- **The call of a field is that of a single parameter of its type**, but for a list of text, which is `list()` with `text()` in its block and not `textArray()`. It is the one that fits, not a near one: `int8` for an `int4` field is refused and `int4()` named. The number of the fields must be that of the type. NULL goes to every field (`q.int8(null)`, `textOrNull`, `compositeNull`). Enums, `citext` and domains over text take `text()`.
  What does not fit is `Fail.Untyped`: nothing was sent, and the message names the place ("the field 2 of the element 1 of the list for $1"). A field of the type `int2` or `oid` has no function of its own: `int4()` and `int8()` both go there, also in a list or a range in it, and a number that is too large for it is `Fail.Config`, with nothing sent.
- **The row of a table** is not learned: write `ROW($1, $2)::t`, with a parameter for each column. Nothing of the client's checks such a value, and a kept statement with it goes wrong after the table was altered: "After an `ALTER TYPE`" under [The statement cache](#the-statement-cache-and-poolers).
- **A type that is altered meanwhile** is the reason for two small statements of the client's own beside each statement with such a value, always, on a direct connection too: the server does not notice that the fields under the same type have changed, and would read an `int8` as the bits of a `float8`. One stands in front of the
  statement and asks whether the type is as `learnTypes()` found it; one stands behind it and asks whether any field was altered since then, also for a moment only. Both go in the same flight, so there is no round trip more. When one says so, the call fails with `Fail.Untyped`. The message says what ran: nothing when the first one failed; when the second one did, the server has taken the statement back, and the value is not stored.
  Then call `learnTypes()` and repeat it; in a pool give the connection back. What a PL/pgSQL function kept of the old type is another matter: the same place under [The statement cache](#the-statement-cache-and-poolers) says what it does.
- **Refused though the value would be right**, until the next `learnTypes()`: a field that got another name, an `ALTER ATTRIBUTE` to the type that it has, another `COLLATE`, and a change that was taken back. The server writes a new version of the field each time, and that is what the second statement asks for. Another name, owner or schema of the type itself, and a table made with it, change nothing.
- **What the second statement needs**: the server's function `pg_catalog.currtid2()`, the right to call it, and `SELECT` on the whole of `pg_catalog.pg_attribute`; everybody has both rights unless they were taken away. Without the function or the right to it `learnTypes()` still learns all your types, and composites are read; sending one is `Fail.Untyped`, with nothing sent, and the message says why. The text of the value, `$1::text::pt` with `text()`, always goes. After the right was given call `learnTypes()` again; in a pool each connection that stands goes on refusing until it learns again or is replaced. When the right is taken away after the call, the next statement with a composite fails with the server's 42501 and is taken back; learn again then, or give the connection back to a pool that learns.
- **What the client's checks do not see**: a transaction that makes or alters a type, calls `learnTypes()`, and then runs a statement that itself alters the type of its own parameter and takes that back before it ends.
- **What a refusal does not take back** is what the server never takes back: a sequence that the statement moved keeps its number.
- **What a `CALL` committed by itself stays.** When the type changes while it runs, or in the moment before it begins, the call fails with `mayHaveRun` true, and what the procedure committed can hold a value that it read wrong: look at it before you repeat the call.
- **Rows that you have read already do not count** when `next()` ends with this failure, as with every failure at the end of a query. `one`, `maybe` and `exec` give nothing out before.
- **In a batch** the second statement stands at the end, for all of them, and in front of each statement that could commit what came before (a `COMMIT`, a `CALL`, whatever is not a SELECT, INSERT, UPDATE, DELETE, MERGE, VALUES, TABLE or WITH). When a type was altered its failure is that of the batch, at the place of the first statement whose value it speaks for; another error there, a cancel say, has the place of the last statement in front of it.
  A batch whose plain `SELECT f()` alters the type after its last use is refused though nothing was wrong; nothing of it is kept.
- **Not noticed**, when the type changes at that very moment: a field that is added while a statement of a `REPEATABLE READ` or `SERIALIZABLE` transaction runs (a value that is stored as text has an empty field more then, `(7,xy,)`); what a deferred trigger reads, since it runs at the end of the transaction, behind both statements; and `DECLARE .. CURSOR` with such a value, when the type changes between that call and a `FETCH`.
- **At most 200 different composite types** go in the values of one statement, those inside others counted. More is `Fail.Config`, with nothing run: the server's memory for the check in front of the statement grows by the square of their number, 51 MB for 100 types, 136 MB for 200 and 2.7 GB for 1,000 (PostgreSQL 17.12). The check behind it has no such limit, and so the statements of a batch can have any number together. The number of the values and rows is not limited.
- **Cost.** The server reads and plans the two small statements anew each time. They add no round trip, but for a single small statement on a near server they are most of its time. Many rows belong into one statement with a list, which has the two once:
  `INSERT INTO t SELECT * FROM unnest($1::pt[])` with `compositeList` for the columns of a table, or `INSERT INTO t (c) SELECT unnest($1::pt[])` for a column of the type. A `batch` is the second best: each of its statements has one of the two. A statement without a composite costs what it did. A field that was dropped from a type stays in the server's catalogue and is looked at each time: 0.3 us for each one, so a type with 1,500 of them costs 0.5 ms more; `DROP TYPE` and a new one end that.

Microseconds for each row, a type of five fields, client and server on one machine (ARM64, PostgreSQL 17), with `statementCache(50)`; the last column with a wire of 1 ms for a round trip between them:

| | direct | behind PgBouncer | direct, 1 ms away |
|---|---|---|---|
| an `INSERT` for each row, a composite, the types asked each time | 139 | 243 | 2,206 |
| an `INSERT` for each row, a composite, the types remembered | 112 | 190 | 1,147 |
| an `INSERT` for each row, five plain parameters | 31 | 56 | 1,063 |
| a batch of 100, a composite each | 36 | 37 | 46 |
| a batch of 100, five plain parameters each | 5.3 | 6.9 | 16 |
| one `INSERT` with a list of 100 composites | 3.9 | 5.1 | 14 |

**Dates.** `date(c)`, `timestamp(c)` and `timestamptz(c)` (and `OrNull`) give a `PgDate`, a `PgTimestamp` and a `PgTimestamptz`: the number of the wire (days, or microseconds, since 2000-01-01;
a timestamptz is in UTC) and the calendar of the standard library: `value.dateTime()` is a `DateTime` (UTC, an astronomical year: the year 0 is 1 BC, which the server writes `0001 BC`) or
null for an infinity, `pgDate(year, month, day)` is null for a day that does not exist or that the server does not hold (4714-11-24 BC to 5874897-12-31), and `pgTimestampOf(dateTime)` and
`pgTimestamptzOf(dateTime)` make the values, null outside the server's range (4714 BC to 294276) or for a field that is no calendar time. The nanoseconds of a `DateTime` are cut to microseconds,
**towards the past**: the digits of the fraction after the sixth are dropped (`1999-12-31 23:59:59.999999999` is `23:59:59.999999`, never `2000-01-01 00:00:00`). `pgDateInfinity()`,
`pgDateMinusInfinity()` and the same for the two timestamps are the infinities; `value.text()` is the server's own text of the value (years before 1 end in ` BC`, a timestamptz is in UTC as `+00`).
A timestamp and a timestamptz are never taken for each other: `timestamp()` of a timestamptz column is `Fail.Decode` and names `timestamptz()`, and the reverse. A number outside the server's range, made by hand, has no calendar time (`dateTime()` is null) and no text; the server never sends one.

**As parameters.** `params().date(v)` goes in binary with its type declared. `params().timestamp(v)` and `params().timestamptz(v)` go as text with their type left open, and the type that the server describes for the place is checked, for a NULL as for a value (the NULL goes open too, so that `coalesce($1, ts)` does not shift the column by the zone). Any place but the value's own type is `Fail.Untyped`, because a bare cast converts by the session's time zone and stores another value in silence. Give the parameter that the column has, or say the zone; the message names the way by the type found:

- a timestamptz for a `timestamp` or `time` column, or a domain over timestamp, date or time: `$1::timestamptz AT TIME ZONE 'UTC'`;
- a timestamp for a `timestamptz` column, or a domain over it: `$1::timestamp AT TIME ZONE 'UTC'`;
- for a `date` column, in INSERT, SET and a comparison alike: `params().date(v)`, or `($1::timestamp)::date` and `($1::timestamptz AT TIME ZONE 'UTC')::date` (the time of day counts in a comparison, so the cast alone is not enough there);
- a type of your own (a domain: the client cannot know what it is over): the message gives both casts with their condition;
- the value's own type in a domain over it, or a `text`, `varchar`, `time` (for a timestamp) or `timetz` (for a timestamptz) column: the bare cast, `$1::timestamp` or `$1::timestamptz`.

Where the server leaves the type open (`SELECT $1`, `$1 + interval '1 day'`, `date_trunc('day', $1)`, `extract(.. FROM $1)`) write the value's own type: `$1::timestamp` for a timestamp, `$1::timestamptz` for a timestamptz. A `date` against a timestamptz means midnight in the session's zone.

**numeric.** `numeric(c)` and `numericOrNull(c)` give a `PgNumeric`: the digits of the wire, kept exactly, so that a value keeps its scale (`12.30` stays `12.30`). `value.text()` is the server's own text,
`scale()` the number of digits after the point, `isNaN()`, `isInfinite()` and `isNegative()` say what the server says of NaN and the infinities. There is no arithmetic, no conversion to a float (it would round
in silence) and no `==`: the server says `1.0 = 1.00`, and equality of digits and scale would not. What a program does with an amount is `units(scale)`, the whole number of 10^-scale (`12.30` at scale 2 is
1230, `12.3` at scale 2 too; a digit that would be lost, a value outside the I64 and NaN or an infinity give null; a negative scale counts tens (-1), hundreds (-2) and so on: `1200` at -2 is 12), and `pgNumeric(units, scale)`, which makes
the value back (null for a scale below 0 or over 16383). To write a numeric, `params().numeric(value.text())` is exact and declared `numeric`. The reader and `text()` are one: a value that the server never sends
(a digit over 9999, a zero digit first or last, a scale over 16383, a width that does not fit its digits) is `Fail.Decode`, with `::text` as the remedy; for NaN and the infinities the weight and the scale that
come with them are of no meaning.

**time.** `time(c)` and `timeOrNull(c)` give a `PgTime`: the microseconds since midnight, 0 to 86,400,000,000. `24:00:00` is a value (the server sends it, takes it and compares it as the
end of the day), so the hour of a `PgTime` is 0 to 24; `pgTime(hour, minute, second, micro)` makes one and gives null for a time that does not exist (the 24th hour only as exactly 24:00:00).
`hour()`, `minute()`, `second()`, `microsecond()` and `text()` (`12:34:56.789012`, the fraction without trailing zeros) are the server's; two times are equal when their numbers are, and they are ordered. The column
must be a `time`: a `timetz` is read with `::time` in the SQL (the zone is dropped), anything else is `Fail.Decode` with the remedy. A `time` goes as a parameter in binary with its type declared
(`params().time(v)`, `params().time(null)`): a time is never changed by its place, and the declared type is what lets `date_trunc('hour', $1)`, `extract(hour FROM $1)`, `d + $1` and `coalesce($1, c)` mean a
time. Into a `timetz` column it takes the zone of the session, as a literal would; into a timestamp, a date or an integer it is the server's own error.

**interval.** `interval(c)` and `intervalOrNull(c)` give a `PgInterval` of `months`, `days` and `micros`, as the server keeps them: a month is not 30 days and a day is not 24 hours, and the server says
`1 mon = 30 days`, so there is no `==` (compare the three numbers when that is what is meant). `text()` is the server's text in the style `postgres` (`1 year 2 mons -3 days +04:05:06.7`) whatever `IntervalStyle` the session
has, for the value and for `text(c)` of the column alike. The infinities of PostgreSQL 17 are values (`isInfinite()`, `pgIntervalInfinity()`, `pgIntervalMinusInfinity()`, text `infinity` and `-infinity`); an interval
is infinite when all three parts are at their extreme, and every other 16 bytes are a finite interval, one with months or microseconds at the largest too.

**As a parameter.** `params().interval(v)` goes as text with its type left open, and it is meant for a place that is an interval: an `interval` column, `iv = $1`, `ts + $1`, `tz + $1`, `tm + $1`. After
`learnTypes()` a domain over `interval` is such a place too. Everywhere else the call fails, in one of two ways: with the server's own error when it cannot read the text as the type of the place (22007, 22P02) or
cannot choose a function (42725), and with `Fail.Untyped` when it could (text places, `SELECT $1`, `$1::text`, a domain that is not learned, a NULL, `infinity` at a timestamp, a value such as `02:00:00` at a `time`).
A declared `interval` would be taken by a `time` column by its assignment cast, which wraps at 24 hours and drops the months and days, and an open one by a timestamp, timestamptz or date column as `infinity`, which is
why it is checked.

- Where you mean an interval, write `$1::interval`: `ts - $1::interval`, `d + $1::interval`, `extract(hour FROM $1::interval)`, `SELECT $1::interval`. A bare `ts - $1` is read by the server as a timestamp minus a timestamp (so
  are `tz - $1`, `d - $1` and `tm - $1` for their types).
- To store a time of day, use `params().time`. The server does store an interval in a `time` column when the cast is written, but it drops months and days and wraps at 24 hours, in silence: `25:00:00` becomes
  `01:00:00`; this is why the failure at a `time` place does not offer `$1::interval` for storing.

What `Fail.Untyped` can mean after the statement has run is said once, under "Casts" below, and holds here as for a float, a timestamp and a list.

**A program with all of them** (`pgTimestamptzOf` and `pgDate` make the values, a `DateTime` of the standard library is the calendar):

<!-- program: 9 -->
```clever
package p9

import pgclient.*
import std.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val id = pgUuid("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11") ?: PgUuid(0u64, 0u64)
    val noon = pgTimestamptzOf(DateTime(2024i64, 2u8, 29u8, 12u8, 0u8, 0u8, 0u32))
    val day = pgDate(2024i64, 2u8, 29u8)
    if (db.one(n, c, b"SELECT $1::uuid, $2::timestamptz, $3::date, 12.30::numeric", params().uuid(id).timestamptz(noon).date(day))) {
      val u = db.uuid(0u64)
      val at = db.timestamptz(1u64)
      val d = db.date(2u64)
      val price = db.numeric(3u64)
      out.println("${u.text()} ${at.text()} ${d.text()}")
      val cents = price.units(2i64) ?: -1i64
      out.println("${price.text()} is $cents cents")
    }
    var ids = Buf<I64>()
    ids.push(1i64)
    ids.push(2i64)
    ids.push(3i64)
    ids.push(99i64)
    if (db.one(n, c, b"SELECT count(*) FROM accounts WHERE id = ANY($1)", params().int8Array(ids))) {
      val found = db.int8(0u64)
      out.println("$found of 4 accounts found")
    }
    if (db.one(n, c, b"SELECT ARRAY['a b', 'c']::text[]", params())) {
      val words = db.textArray(0u64)
      out.println("${words.len} words, the first is ${words[0u64]}")
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11 2024-02-29 12:00:00+00 2024-02-29
12.30 is 1230 cents
3 of 4 accounts found
2 words, the first is a b
```

**Types of your own.** If a column is an enum, `citext`, or a list of one of them, call `db.learnTypes(net, clock)` once after connecting: without it `text()` and `textArray()` refuse such a column and say
what to do (call `learnTypes()` once, or write `::text` in the SQL). The reason is that an enum or a `citext` is a type that was made in your database, with an oid of its own, which the client cannot know until it asks.
The call asks once, with one statement that the statement cache does not keep, for every enum, every domain, every range, every composite type with its fields, and every `citext`-like text type of the database and for their lists (in a test database of 2,000 tables
there were 4,040 types above the built-in ones, and the call read 26 of them: the types of the tables are left out), and keeps the answer on the connection as four small lists (about 17 bytes a type, and 12 for each composite and for each of its fields; no row
copies it). After it `text()` reads an enum, a `citext`, a domain over text and over an enum, and `textArray()` a list of them (a zero byte in such a value, and the single byte 01 of an enum, are refused: no
text of PostgreSQL is that); hstore stays refused with `::text` as the way out, a composite is read with `inside()`, and a range with `range()`. A domain over text is read without the call (the server reports its base type); a list of it, and a list sent to such a place, need the call.
The statement calls the server's function `currtid2()` for each field of a composite, so that the session itself has heard of every change that the answer shows. Where the server has no such function, or this role no right to it, the call asks a second time without it, and composites are then read but not sent ("Composite types as parameters"). In a transaction, where an error would fail the block, it asks first whether it may: one round trip more, unless a call on the same connection has shown it.
When a composite type has other fields than the call before had found (or the same ones, altered in between), or was not known to the call before, it sends `DISCARD PLANS` as well, one more round trip, so that the session forgets what it had planned with the old ones. The first call on a new direct connection is spared that, when nothing was sent before it. Behind a pooler it is not: others have used the server connection before, so there the first call of each new connection takes one round trip more when the database has composite types. Call it again when a type was made, dropped or made again after the call (a dropped and made again type has a new oid; `text()` says that the call did not find the type, and calling it again does).

**Behind a pooler another server can answer than the one that `learnTypes()` asked**, after a switch of the database for example, and the same oid can mean another type there. So behind a pooler every flight whose values were written by what the call found begins with a small statement of the client's own, which fails when the server does not have these types as they were found. A flight stays on one server, so nothing of yours has run then:
- The failure is `Fail.Untyped` with `mayHaveRun` false, and its text says what to do. (A pipeline that is read with `finish()` alone can say true: that is about the whole pipeline, whose other statements were kept. `endResult()` of the refused statement says false.) Outside a transaction: call `learnTypes()` and repeat the statement. In one: `rollback()`, `learnTypes()`, and repeat the transaction. The connection has forgotten the types and its kept statements by then. If the same failure comes again at once, the servers behind the pooler do not have the same types, and this client cannot send values of these types through it.
- A batch pays for one such statement, a pipeline for one in front of each of its statements that needs it: behind a pooler take `batch` for many small statements with such values. On the loopback interface it is 20 us for a range and 65 us for a list of an enum, 90 us for ten types, and in a pipeline of ranges 16 to 21 us for each statement. `copyRows` has it at its end, as it has the one for composites ("Composites in a row"), so rows are refused by `copyEnd()`, and none is stored. A `copyFrom` has none: its bytes are your own.
- On a direct connection nothing is sent for it. The client knows one by the number of the server's process, which the login and `learnTypes()` must both name, and PgBouncer from 1.26 on also says that it is there; for a pooler that hands on the server's own number and says nothing there is the option `behindPooler()`, which can only add the check, and the `DISCARD PLANS` of a first `learnTypes()`, and never take them away. Without the option a new connection through such a pooler can get NULL for a field of a composite type that was altered, from a function that somebody had called there before.
- **What it does not see**: the first use of a statement with `textArray()` or `interval()` for a place of a type of your own. The type of the place comes with the answer then, too late for a check, and the value went as text, which is stored as that text when the place is a text type there. Once the statement cache keeps the statement it knows the place, and the value is checked; **with the cache off, as it is by default, every use is a first one**. `list()` asks for the type of its place first, so a list that goes through it is checked each time.
- **What it can refuse though nothing is wrong**: a statement in a transaction with an imported snapshot that is older than the type.
- **Not checked on a direct connection**: an oid that is given out a second time. The type that you learned was dropped, and the server's counter of oids has come round to its number, which takes more than four thousand million of them. That is rare, and nothing says so. `learnTypes()` again, or a new connection, cures it.
- **Reading is not checked**: after such a switch a value inside a record, a list or a range can be read wrong, without a failure, until `learnTypes()` is called again. When you know of a switch, call it on every connection, or open new ones.

This is made for PgBouncer and was run with it. A pooler that sends the parts of one flight to different servers breaks it. The call needs the right to run `pg_backend_pid()`, which everybody has unless it was taken away; without the right to `currtid2()` it works all the same, see above. Built-in types, their lists and their ranges are not touched by any of this.

The call works behind PgBouncer, in a transaction and in a block. The library never calls it by itself, except in a pool whose options say `learnTypes()`.
If the call fails (a role that may not read `pg_type` gets the server's 42501, a failed transaction 25P02) it learns nothing and forgets what it knew. A call that is refused before it sends anything (a result still
open, a series, or a failure that you have not looked at: it gives what every other call gives) leaves what was known as it was: look at `err()`, leave the state, and call it again. What it knows also makes two refusals exact: a list for a place that is a learned text type, enum or domain over one is
`Fail.Untyped` (`= ANY($1)` is right there), and the failure text for a timestamp, a timestamptz or an interval at a domain says what the domain is over (an unlearned one gets both ways, with their conditions).
Program 10 below uses it.

**An enum, a time and an interval** (`learnTypes` for the enum, `pgTime` for a time of day, `PgInterval` for months, days and microseconds):

<!-- program: 10 -->
```clever
package p10

import pgclient.*
import std.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"DROP TYPE IF EXISTS mood", params())
    db.exec(n, c, b"CREATE TYPE mood AS ENUM ('sad', 'ok', 'happy')", params())
    // an enum is a type of this database: call learnTypes() once, then text() and textArray() read it
    if (db.learnTypes(n, c) && db.one(n, c, b"SELECT 'happy'::mood, ARRAY['sad', 'ok']::mood[]", params())) {
      val moods = db.textArray(1u64)
      out.println("${db.text(0u64)}, and a list of ${moods.len}: ${moods[0u64]}, ${moods[1u64]}")
    }
    db.exec(n, c, b"DROP TYPE mood", params())
    // a time of day goes with its type declared, an interval as text that the server's type is checked against
    val lunch = pgTime(12u8, 30u8, 0u8, 0u32) ?: PgTime(0i64)
    val span = PgInterval(1i32, 2i32, 5400000000i64)
    if (db.one(n, c, b"SELECT $1 + $2::interval, $2::interval, 'infinity'::interval", params().time(lunch).interval(span))) {
      val later = db.time(0u64)
      val back = db.interval(1u64)
      val never = db.interval(2u64)
      out.println("${lunch.text()} plus ${span.text()} is ${later.text()}")
      out.println("${back.months} month, ${back.days} days, ${back.micros} microseconds; ${never.text()} is infinite: ${never.isInfinite()}")
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
happy, and a list of 2: sad, ok
12:30:00 plus 1 mon 2 days 01:30:00 is 14:00:00
1 month, 2 days, 5400000000 microseconds; infinity is infinite: true
```

**Casts.** A value that goes with its type open (a float, a timestamp, a timestamptz, an interval, a list of text) takes the type of its place: where the server leaves the place open it has none, and the expression
needs a cast: `$1 + interval '1 day'`, `date_trunc('day', $1)`, `extract(.. FROM $1)`, `unnest($1)`, `cardinality($1)`, `SELECT $1`, `$1 IS NULL OR x > $1`, `concat($1)`, `to_json($1)`
are written with the value's own type: `$1::timestamp`, `$1::timestamptz`, `$1::interval`, `$1::float8` (`$1::numeric` and `$1::float4` beside such columns), and `$1::text[]` for `unnest` and `cardinality`. A list for a place of a type of your own over text (`citext`, a domain) is not noticed until `learnTypes()` has been called, in a comparison, an INSERT or a SET: see Lists.

**`Fail.Untyped` can come after the statement has run**, and `mayHaveRun` says so. Outside a transaction an INSERT that is refused in this way has stored its row, with what the server made of the value.
Look at the table before you correct the call and repeat it, or run such statements in `transaction()`, which then commits nothing. Without the statement cache (the default) this is so at every use; with the cache a single
call sends nothing once the statement is an entry (from the third use), while a batch and a pipeline still do. A program that writes the cast in the SQL from the start never meets it.

## Failures

- `ok()` is true when nothing has failed and changes nothing. When `next()` has become false and `ok()` is true, with no `skip()` before, every row was read. `err()` returns the failure (a value of its own: `kind`, `sqlstate`, `message`, `detail`, `hint`,
  `constraint`, `position`, `step`, `query`, `mayHaveRun`, `context`) and is the one call that counts as looking at it. `describe()` is for logs: it leaves out the message of class 22,
  because the server quotes the parameter there; `err().message` has it. `context` says where the server was: for a COPY the table, the line and the column, with the refused value, so `describe()` leaves it out too.
- **A failure stays until `err()`** has been called. Until then no call that starts something sends anything, so a mistake cannot reach the next statement; `pgWith` and `close()` report it.
- **A call that is refused because a result is open** (`Busy`) sends nothing. Look at it with `err()` and go on with `next()`, or with `finish()` in a series: then the result goes on as if the call had not been made, `affected()` at its end included. (A `skip()` or `endResult()` as the first call behind it still has the `Busy`: `skip()` is true, but `affected()` is 0 and `err()` gives the `Busy` again, and `endResult()` is false although the statement worked.) If nobody looks, the next `next()` is false and the rest is dropped; the failure then speaks of the statement of that result too, and its
  `mayHaveRun` is true when an `INSERT .. RETURNING`, say, may have stored its rows.
- **A getter that does not fit fails the connection** (NULL where none was expected, another type, a column that is not there, no row before the first `next()` or behind the last). It gives 0, `false` or `""`, and that
  value cannot reach the database, because no later call is sent until `err()` has been called for each. It can reach a file or a screen; `row.ok()` prevents that.
- **`mayHaveRun`** is false only when it is certain that the statement had no effect. It is true for a connection that was lost with the statement sent and not answered (an error that was read keeps its answer, also when the session ends right behind it), and for a statement that the client does not know
  to be harmless (a `CALL` that commits and then fails). It speaks of what a rollback would have undone, rows and DDL; it does not speak of `nextval`, a session-level `SET`, `LISTEN`,
  `PREPARE`, advisory locks and the like. `isRetryable()` is true for a deadlock (40P01) and a serialization failure (40001) that certainly had no effect, and for nothing else.
- **A COPY that writes a file or runs a program on the server** (`COPY .. TO '/file'`, `TO PROGRAM`, `FROM PROGRAM`) does something that no rollback undoes. When it fails, `mayHaveRun` is true inside a transaction too, whichever call sent it, unless the server refused the statement before running it.
  Only the failure of the COPY itself says so: **a transaction that contains such a COPY must not be repeated on `isRetryable()`**, for a later statement, or the COMMIT, can fail with 40001 when the file is already written, and that failure speaks of its own statement. The client looks for the words TO and
  PROGRAM in the text and does not parse it, so a COPY with a name like `to` can say true without a file. Of a script it knows only the whole text: the word COPY and a TO without STDOUT or STDIN behind it, anywhere in it and in a comment too, are enough, and then no failure of that script in a transaction is `isRetryable()`.
- **Memory.** A program that sends or reads large values needs a heap larger than the default: it says `@limits(heap = ..)` on `main`, and `maxMessage(..)` for the longest message it accepts (a list of N text elements needs about 40 bytes of heap for each, see Lists) (16 MiB by default; a longer one ends the call with `TooLarge`). A result left open (`query()` and no `next()` to its end) is a failure when the connection is closed.
- **A copy of the connection** (`share()`) is noticed: the one used second is refused (`Closed`) and gives up, and it gives out nothing that it had kept: no notification and no row. Only `next()` does not ask first: it can still be true for rows that this copy had received already. They are the right ones, and `ok()` is false behind them. When one copy has closed the connection, or it ended, the others are refused too, and none of them touches the socket again.

<!-- program: 3 -->
```clever
package p3

import pgclient.*

fun add(db: &mut Pg, net: &mut Net, clock: &mut Clock, email: &String, age: I64?): String {
  val p = params().text(email).int8(age)
  if (db.exec(net, clock, b"INSERT INTO users (name, email, age) VALUES ('new', $1, $2)", p)) {
    return "added"
  }
  val e = db.err()
  if (e.isUniqueViolation()) { return "already there" }
  if (e.mayHaveRun) { return "not known whether it was added: ${e.describe()}" }
  "not added: ${e.describe()}"
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val first = add(db, n, c, "ada@example.org", 36i64)
    val again = add(db, n, c, "new@example.org", null)
    val twice = add(db, n, c, "new@example.org", null)
    out.println("$first, $again, $twice")
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
already there, added, already there
```

## A time limit that keeps the connection

`timeout(ms)` is the time one call may spend waiting for the server (30 s unless told otherwise; the program's own time between two rows does not count, nor what this library needs to build a large message: about 5 ms for each MB). When it is reached the library does not just
close the connection: it takes one last look at the socket (a result that has arrived is not lost), then **sends a cancel on a connection of its own**, reads on for the grace time (`cancelGrace(ms)`, default 2,000) and says
`Fail.Timeout`. The connection stays usable. A call can take up to the limit plus the grace time. `cancelGrace(0)` closes the connection at the limit instead.

<!-- program: 4 -->
```clever
package p4

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram().timeout(300u64)
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val done = db.exec(n, c, b"SELECT pg_sleep(30)", params())
    val why = db.err()
    out.println("done $done, a timeout ${why.kind == Fail.Timeout}, ${why.sqlstate}, may have run ${why.mayHaveRun}")
    if (db.one(n, c, b"SELECT 42::int8", params())) { out.println("the connection is there: ${db.int8(0u64)}") }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
done false, a timeout true, 57014, may have run false
the connection is there: 42
```

The rules:

- A statement that the server cancelled (57014) is a `Fail.Timeout`; `mayHaveRun` is as for any error that was read (false for a plain statement, true for a `CALL`, a `DO`, `CREATE INDEX CONCURRENTLY` ..). **A time limit now stops long work** such as `CREATE INDEX CONCURRENTLY`, which can leave an invalid index behind: give such a statement its own `timeoutOnce(NO_LIMIT)`.
- **A call that the limit has struck never says success.** A statement that ended by itself in that moment is a `Fail.Timeout` with `mayHaveRun` true and the text "the server had finished the statement: it may have taken effect": the library cannot tell it from a commit whose wait for a standby was cut. The same holds for what a batch, a script or a pipeline had unanswered at the strike (see "Batches, pipelines and scripts"), and `finish()` is false after it.
- In a transaction block a statement that was cancelled leaves the block Failed (`status()` says `Tx.Failed`): `rollback()` ends it, and `transaction()` rolls back and says false with the Timeout. A `Timeout` that ended without a cancel (a statement that finished) leaves the transaction open and good: a program that returns true commits it.
- No cancel is sent, and the connection is closed at the limit, for a statement that ends a transaction (COMMIT, END, PREPARE TRANSACTION, ROLLBACK), a statement whose bytes have not all left, and a login. It is closed too when no proof of an end came within the grace time, when the cancel connection did not end cleanly, and when a FATAL or a malformed message was read. In a transaction block a connection that is closed this way takes the open transaction with it: `status()` is `Tx.None`, the next call says `Fail.Closed`.
- A 57014 that nobody asked for (the session's `statement_timeout`) stays a `Server` failure. A limit reached while the statement waits in a pooler's queue closes the connection after the grace time, and the statement may still run later.
- The look-up of a host name is the system's (`getaddrinfo`) and has no limit: give the host as an address (`b"127.0.0.1"`) when that matters. Connecting and the login have a limit of their own, `connectTimeout(ms)`.
- **A login with `scram()` needs some time of its own.** The server says how many iterations the password has (4,096 as PostgreSQL makes it), nothing can interrupt their calculation, and so it is not begun when less than 1 ms is left for each 250 of them: 17 ms for 4,096, 4 s for 1,000,000 (it takes about a quarter of that). `pgConnect` answers `Fail.Timeout` then, "the time is too short for the login", as for any other end of `connectTimeout`, and `mayHaveRun` is false. A count outside `scramIterations(least, most)` (4,096 to 1,000,000 unless told otherwise) is refused as `Fail.Connect`, however much time there is.

## Cancelling from another task

`db.canceller()` gives a value (`PgCancel`) that can be copied and used from a task of its own, with its own `Net` and `Clock` (`net.split()`): `cancel(net, clock, ms)` cancels the call that is running on that connection.

<!-- program: 5 -->
```clever
package p5

import pgclient.*

fun nap(net: &mut Net, ms: U64) {
  var evs: Array<U8, 16> = [0; 16]
  val p = net.poller()
  net.wait(p, evs, ms)
  net.close(p)
}

suspend fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val (mn, rest) = net.split()
  val (mc, restC) = clock.split()
  val (cn, _) = rest.split()
  val (cc, _) = restC.split()
  var n = mn
  var c = mc
  val password = args.env(b"PGPASSWORD") ?: b""
  var db = pgConnect(n, rng, c, pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram(), password)
  val handle = db.canceller()
  var said = false
  var done = true
  scope {
    var n1 = cn
    var c1 = cc
    val t = spawn {
      nap(n1, 150u64)
      handle.cancel(n1, c1, 3000u64)
    }
    done = db.exec(n, c, b"SELECT pg_sleep(30)", params())
    said = t.await()
  }
  val why = db.err()
  out.println("done $done, the handle said $said, cancelled ${why.isCanceled()}, ${why.sqlstate}")
  if (db.one(n, c, b"SELECT 42::int8", params())) { out.println("the connection is there: ${db.int8(0u64)}") }
  db.close(n)
  0u8
}
```

```text
done false, the handle said true, cancelled true, 57014
the connection is there: 42
```

- **True says that the server took the request, not that something was cancelled**: it can be too late (the statement has ended) or too early (parameters still on their way, a call that waits in a pooler's queue): ask again if the call goes on. It is false when nothing was running, when the session is over (a handle of an earlier session never touches a later one), when no connection could be made, and when the request was given up (`ms` is the whole time for it; at most 600,000).
- **What the cancelled call says** is the server's own failure: `Fail.Server`, SQLSTATE 57014, `isCanceled()` true, `mayHaveRun` as for any error that was read. When the time limit and the handle meet, the call fails with 57014 either way (`Server` or `Timeout`); `isCanceled()` says both.
- **A request that is under way when the next call starts holds that call back** (up to its limit) until it has ended, so it cannot hit it; a request that was given up closes the connection at the next call. A request is sent only to the call that was running when it was entered. **No promise** is made for a proxy that closes the cancel connection before it has passed the cancel on, nor for a pool that shares one server connection between clients (a request can then hit another client's statement).
- The key of the session is in no string, no failure and no log.

## Suspended calls, for tasks

A call that waits holds its thread. In a program that runs many tasks (`spawn` in a `scope`), a call of the client that waits for the server should hold the task and not the thread, so that a few threads serve many connections.
Every call of one connection that waits has a suspended twin with the same name and `Async` after it, that only a `suspend fun` can call:

| blocking | suspended |
|---|---|
| `pgConnect` | `pgConnectAsync` |
| `db.one`, `maybe`, `exec` | `oneAsync`, `maybeAsync`, `execAsync` |
| `db.query`, `next`, `skip` | `queryAsync`, `nextAsync`, `skipAsync` |
| `db.commit`, `rollback` | `commitAsync`, `rollbackAsync` |
| `db.prepare`, `queryPrepared` | `prepareAsync`, `queryPreparedAsync` |
| `db.copyFrom`, `put`, `copyEnd`, `copyStop` | `copyFromAsync`, `putAsync`, `copyEndAsync`, `copyStopAsync` |
| `db.copyTo` | `copyToAsync` |
| `db.listen`, `unlisten`, `notify`, `notification` | `listenAsync`, `unlistenAsync`, `notifyAsync`, `notificationAsync` |
| `db.learnTypes` | `learnTypesAsync` |
| `handle.cancel` (a `PgCancel`) | `handle.cancelAsync` |

The twin does what its original does, call by call: the same failures in the same order (a failure that nobody has looked at is still reported by the next call), `mayHaveRun`, the time limit and the cancel at its end, the grace time, the cache. It is derived
from the original by a tool, not written twice (docs/DESIGN.md, "Suspended calls"), and the suites of the calls that have a twin run through the twins as well: `ASYNC=1 tests/run.sh --suite NAME` makes the test programs of a suite suspended with the same tool. The list that `--full` runs (and `--async` runs alone) is live, tx, cache, cancel, canceller, faults, listen, notices, getters, nullpar, kill, rows, bytes, cancelkill, cachekill, pooler, model, cancelmodel, many, cachetx, the type suites (typesuuid, typestime, typesnum, typesti, typespar, typesarr, typeslearn), compsend, compgate, cancelkey, cancelrace and notsleak; the suites of `batch`, `pipeline` and `script` (the series suites) do not and cannot. A call that does not wait has no twin: the getters, `begin`, `close`
(it sends nothing and waits for nothing), `closePrepared`, `err`, `ok`.

**Not suspended** in this version: `batch`, `pipeline`, `script`, `nextResult`, `endResult`, `finish`, `each`, `transaction` and `pgWith`. `each`, `transaction` and `pgWith` take a block, and a block cannot suspend; the other six (`batch`, `pipeline`, `script`, `nextResult`, `endResult`, `finish`) are
not derived yet. In a task, a transaction is written with `begin()`, the suspended calls and `commitAsync()` or `rollbackAsync()`; what `transaction()` does for you at the end of its block (the commit, or the rollback when the block failed) is then yours to do. Calling a blocking
call in a task works in the default build, and holds its thread until it returns; with `--via-c` do not mix a blocking and a suspended call on one connection (a blocking call right after a cancelled suspended one waits for the thread that the task of the cancel needs, and its connection is lost).

**A host name is looked up blocking.** `pgConnectAsync` makes the connection without holding a thread, but the look-up of a name (`connectStart` of the runtime) blocks the thread for as long as the resolver takes: give an address where that matters. A name with more than one address (`localhost` is often 127.0.0.1 and ::1): `connectStart` of the C route starts the first address only (the default runtime goes on to the next address when one fails at once), so when it fails at once the suspended call asks `connectTimeout` once, with the time that is left, which tries every address in turn and **holds the thread** for that time at the most; a first address that never answers has used up the limit before the second is tried (the blocking call gives each address its share). The same words of the server come from both calls (`tests/susp`, with a server on ::1 only; where the container has no ::1 it says NOT TESTED).

**A connection belongs to one task.** A `Pg` is not sent from one task to another (the compiler refuses it); a task that needs a connection makes its own, as the program below does. The cancel by the handle is the way across: `db.canceller()` is a plain value that another
task uses with its own `Net` and `Clock` (`cancelAsync`). Four tasks, a connection each:

<!-- program: 11 -->
```clever
package p11

import pgclient.*

// one task: a connection of its own, one statement, and what it found is added to `found`
suspend fun lookup(found: &Atomic<U64>, failed: &Atomic<U64>, net0: Net, rng0: Rng, clock0: Clock, password: Bytes, id: I64) {
  var net = net0
  var rng = rng0
  var clock = clock0
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  var db = pgConnectAsync(net, rng, clock, options, password)
  if (db.oneAsync(net, clock, b"SELECT count(*) FROM accounts WHERE id = $1", params().int8(id))) {
    found.fetchAdd(db.int8(0u64).truncU64())
  } else {
    failed.fetchAdd(1u64)
  }
  db.close(net)
}

suspend fun main(io: Io): U8 {
  val (out, _, _, _, clock0, rng0, net0, args) = io
  var net = net0
  var clock = clock0
  var rng = rng0
  val found = Atomic<U64>(0u64)
  val failed = Atomic<U64>(0u64)
  scope {
    for (i in 0u64 until 4u64) {
      val (n1, r1) = net.split()
      val (c1, q1) = clock.split()
      val (g1, h1) = rng.split()
      net = r1
      clock = q1
      rng = h1
      val password = args.env(b"PGPASSWORD") ?: b""
      val id = if (i == 3u64) { 99i64 } else { i.truncI64() + 1i64 }
      spawn { lookup(found, failed, n1, g1, c1, password, id) }
    }
  }
  if (failed.load() > 0u64) {
    out.println("${failed.load()} of 4 tasks failed (the password? db.err().describe() in the task says why)")
    return 1u8
  }
  out.println("${found.load()} of 4 accounts found by 4 tasks")
  0u8
}
```

```text
3 of 4 accounts found by 4 tasks
```

**The time of a wait counts as the server's.** A task that waits for a thread (the other tasks hold them all, or one computes for a long time) counts that time against the limit of its call, as it counts the server's: with fewer threads than busy tasks a statement can strike its limit that the server had answered in time, and `cancelAsync` can, rarely, say false for a cancel that the server took when its own end comes after the limit (the call then ended with 57014 and the next call finds the connection closed). With enough threads neither happens.

Two things to know. A suspended function that holds many connections builds slowly and needs much memory in the compiler (every `Pg` is a large value in its frame): one connection to a function, as above. And the time of a wait on the C route (`clever build --via-c`) is looked at again every 5 ms by the client, so a
call ends when the server answers and not at its time limit (tests/susp.sh builds it both ways). That is the price of a suspended call there: in one measurement (ARM64, the server on the same machine, release build) an `exec` took 7.1 ms and a COPY of one row,
which waits twice, 14.1 ms; blocking through C they took 0.03 and 0.05 ms, suspended in the default build 0.04 and 0.05 ms.

## Notices and LISTEN

What the server says that is no failure (`RAISE NOTICE`, a WARNING) is kept for you: `db.notice()` gives the oldest as a `PgNotice` (`severity`, `sqlstate`, `message`) or null, at any time; the newest 64 are kept, `noticesLost()` counts the ones that were dropped. A notice never makes `ok()` false.

<!-- program: 6 -->
```clever
package p6

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"DO 'BEGIN RAISE NOTICE ''hello''; END'", params())
    val note = db.notice()
    if (note != null) { out.println("notice: ${note.message}") }
    db.listen(n, c, "orders")
    db.notify(n, c, "orders", "42")
    val k = db.notification(n, c, 1000u64)
    if (k != null) { out.println("${k.channel} ${k.payload}") }
    val none = db.notification(n, c, 100u64)
    out.println("then nothing: ${none == null && db.ok()}")
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
notice: hello
orders 42
then nothing: true
```

`listen()` and `unlisten()` take the channel as a name: 1 to 63 bytes (counted in the server's encoding: the server cuts a longer name with only a notice), no zero byte, any other character, a double quote too. An empty
name, a longer one and one with a zero byte are `Config` and nothing is sent. `listen()` is also `Config`, nothing sent, when the pooler has announced transaction or statement mode (it would never be delivered);
PgBouncer 1.24.1 announces nothing, so test it: listen, notify yourself, wait. `notify()` takes the channel and the payload as values.

- **A new login has no LISTEN.** After a lost connection and a new `pgConnect` every `listen()` is to be said again.
- **In a transaction** `listen()` and `unlisten()` hold from its COMMIT on, and the server delivers no notification to a session before its transaction ends: `notification()` in a transaction is `State`, after `begin()` alone (nothing was sent) it may wait. Listen first, then read the table.
- **Two equal notifications in one transaction arrive once**; `notification()` may return a channel that was never asked for: check the name.
- **The channel and the payload are data.** They arrive byte for byte: control characters, the C1 controls and the direction marks are not changed. In a database with the encoding SQL_ASCII the server ends the session that listens (FATAL 22021) when a channel or a payload is no valid UTF-8: one such `pg_notify` ends every listener of that channel. The call that finds it says so with that SQLSTATE, and a new login has to listen again.
- **A notification is never lost in silence.** The ones that arrive during any other call (between rows, between the results of a series, in the grace time of a cancel, behind a 57014) are kept in order, each counted as its channel and payload plus 64 bytes, up to 1 MiB (at most about 16,000). From the first one that does not fit all later ones are dropped and counted, until `notification()` has given out the kept ones and reported the number: a `null` with `err()` of kind `TooLarge`, `mayHaveRun` false. Read often. The one exception is what a copy (`share()`) had kept when `transaction()` closed it: that is gone, and the failure is `Closed`. `close()` with such a loss not yet reported is false (`State`), also for a `LISTEN` that was said by `exec()`: with more than 1 MiB of notifications unread, `close()` and `pgWith()` say `State`. Kept notifications that were not read, below that, do not make it false.
- **`notification(ms)`** goes in this order: an unseen failure; a kept notification (also when the session is over); the number that is missing; `Busy` (a result or a series is open); `State` (in a transaction); `Closed`; else it waits up to `ms` (0: what has arrived, no wait) and gives `null` with `ok()` true when none came. With a result or series open it touches nothing of it (a kept notification is given, else the number that is missing, else `Busy`, and the rows go on as if the call had not been made). It is **no flight**: no number is taken, the time limit of the connection does not apply, and the handle of `canceller()` finds nothing to cancel. It does not notice a peer that vanished while it waits: wait in portions with a small query between them.
- A statement `LISTEN x` inside a batch or script is not tracked by the library (use `listen()`); its notifications are kept all the same.

## Transactions

`begin()` sends nothing: `status()` says `Open` at once, and BEGIN travels in the flight of the next statement, under one Sync. `commit()` is true only when the server answered `COMMIT` and the connection is outside a
transaction afterwards. A COMMIT of a failed transaction is `Fail.Aborted` (the tag ROLLBACK; nothing was kept). **A COMMIT that was cut, timed out or lost its connection after a byte of it left has
`mayHaveRun` true and `isRetryable()` false: it may have been taken.** A program that gets it must not run the transaction again; it looks for the effect (a new connection, a query for what the transaction was to write: a key,
a marker row written in the same transaction) and decides from that.

`transaction` begins, runs the block, and commits only when the block returned `true` and nothing is wrong (no failure nobody looked at, no result left open, the block did not end the transaction itself). Otherwise it rolls back and returns `false`; `err()` says why (or is `None` when the block itself said `false`). It always leaves the connection outside a transaction, or closed. `transaction()` inside `transaction()`, and `begin()` inside it, are `State`. The block is a plain function: a `while` loop in it is refused by the compiler, `each` is fine.

<!-- program: 7 -->
```clever
package p7

import pgclient.*

fun add(db: &mut Pg, net: &mut Net, clock: &mut Clock, id: I64, amount: I64): Bool {
  val p = params().int8(amount).int8(id)
  db.exec(net, clock, b"UPDATE accounts SET balance = balance + $1 WHERE id = $2", p) &&
    db.affected() == 1u64
}

// false with ok() true: one of the accounts does not exist, and nothing was moved
fun move(db: &mut Pg, net: &mut Net, clock: &mut Clock, from: I64, to: I64, amount: I64): Bool {
  for (attempt in 0u64 until 5u64) {
    val done = db.transaction(net, clock) { tx, n, c ->
      val taken = add(tx, n, c, from, -amount)
      taken && add(tx, n, c, to, amount)
    }
    if (done) { return true }
    if (!db.err().isRetryable()) { return false }
  }
  false
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val moved = move(db, n, c, 1i64, 2i64, 50i64)
    val why = db.err()
    if (moved) {
      out.println("moved")
    } else if (why.failed()) {
      out.println(why.describe())
    } else {
      out.println("no such account")
    }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
moved
```

Inside the block the connection is `tx`.

This loop is for work that a rollback undoes. Files written and programs run by a COPY on the server are not undone: a block that contains such a COPY must not be repeated on `isRetryable()`, also when a later statement was the one that failed.

If the block ends the transaction itself (`commit()`, `rollback()`, `COMMIT`, `END`, `ROLLBACK`, `ABORT`, also with AND CHAIN) `transaction()` always fails, whatever the block returns, and its `mayHaveRun` is true unless it is known
that nothing of the block was kept. A block works on the connection it was given: when it puts another one in its place (`db = ..`), nothing is committed at the end and the answer is always a failure (`State`, `mayHaveRun` true, never retryable), also when all went well there, and the one it was given is closed. `pgWith` does the same, and closes the other one too. What `pgWith` answers is about its whole block, not the last statement: `mayHaveRun` is true when anything in it may be stored, and whatever ran outside a transaction counts, a `SELECT` too; so what you want to run again goes into `transaction()` (or behind `begin()`: a `BEGIN` sent as text counts as something that ran). `ROLLBACK TO SAVEPOINT` is not an end. `rollback()` leads out of every state, whatever is unseen, drops an open result, and is true when the connection is outside a transaction and alive.
`close()` in a transaction is `State` (the server rolls it back), and so is `pgWith` that returns inside one. If a copy of the connection is used in the block, `transaction()` is `false` (`Closed`, `mayHaveRun` true) and closes the socket, unless the copy has closed it; the copy is refused afterwards.

## Batches, pipelines and scripts

Three kinds; take the one that fits the work. A **batch** is one Sync: outside a transaction it is one implicit transaction, the first failure of the server skips the rest and undoes it (work that belongs together).
A **pipeline** has a Sync for each statement: each fails alone and the others go on (independent statements). A **script** is the simple protocol: one text, several statements, no parameters, rows as text (DDL, migrations).
Make the list with `queries()` and `q.add(sql, params)`, send it with `db.batch(n, c, q)`, `db.pipeline(n, c, q)` or `db.script(n, c, sql)`, and read it with one loop: `nextResult()`, `next()`, `endResult()`, and `err()`
when `endResult()` is false (`err().query` is the statement, from 0), then `finish()` at the end. A `finish()` that is true says that every statement of a batch or script worked and the end was read; for a pipeline it says that all was read:
a statement that failed was told at its own `endResult()` and is not told again, so check each `endResult()`.

<!-- program: 8 -->
```clever
package p8

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"DELETE FROM points", params())
    var q = queries()
    for (i in 0u32 until 1000u32) {
      q.add(b"INSERT INTO points (x, y) VALUES ($1, $2)", params().int4(i.truncI32()).float8(0.5f64))
    }
    db.batch(n, c, q)
    if (db.finish(n, c)) {
      out.println("1000 inserted")
    } else {
      val f = db.err()
      out.println("statement ${f.query} failed: ${f.describe()}")
    }
    var p = queries()
    p.add(b"SELECT count(*) FROM points", params())
    p.add(b"SELECT 1/0", params())
    p.add(b"SELECT max(x) FROM points", params())
    db.pipeline(n, c, p)
    for (k in 0u64 until 3u64) {
      if (!db.nextResult(n, c)) { break }
      for (r in 0u64 until 1000u64) {
        if (!db.next(n, c)) { break }
        if (k == 0u64) { out.println("statement $k: ${db.int8(0u64)}") } else { out.println("statement $k: ${db.int4(0u64)}") }
      }
      if (!db.endResult(n, c)) {
        val f = db.err()
        out.println("statement $k failed: ${f.sqlstate} at place ${f.query}")
      }
    }
    // the end of the series: all of it was read (a pipeline's failed statement was told above)
    db.finish(n, c)
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
1000 inserted
statement 0: 1000
statement 1 failed: 22012 at place 1
statement 2: 999
```

| the call | returned | then you know |
|---|---|---|
| `batch()`, `pipeline()`, `script()` | true | the first piece was sent (a rest of it may still wait to go out), nothing more |
| | false | `err()` says why; `mayHaveRun` false when nothing of it left |
| `nextResult()` | true / false with `ok()` / false with a failure | a result is open / no more results / `err()` |
| `endResult()` | true / false | the statement worked / `err()` has its failure (a pipeline's statement speaks for itself) |
| `finish()` | true | batch or script: every statement worked and the end was read; pipeline: read to the end |
| | false | `err()` is the first failure, and `mayHaveRun` is true when anything of the whole series was kept |
| `rollback()` | true | outside a transaction, the connection works |
| | false | `err()` says why, never empty |
| `close()` with a series open | false | `State`; `mayHaveRun` true when anything was kept |

- Until the series is read no other call that starts something runs (`Busy`); `rollback()`, `close()` and the end of `transaction()` end it: nothing more is sent, what came is read, and the connection is left clean or closed.
- **`rollback()` undoes nothing that a batch, pipeline or script outside a transaction has done**: it ends the series, and `true` only means "outside a transaction and alive". Use `transaction()` or `begin()` when the statements must be undone together.
- **After an early `rollback()`, `close()` or a loss, up to 1,016 statements of a pipeline outside a transaction may have run beyond those whose results you read** (each commits by itself): the failure says so (`mayHaveRun` true, `isRetryable()` false).
- `begin()` in front of a pipeline or a script costs one round trip more (its BEGIN goes out alone and is answered; if it fails nothing of the series is sent and the block stays failed until `rollback()`); in front of a batch it costs none. A batch answers `PREPARE TRANSACTION` outside a block with the tag ROLLBACK and commits what came before it.
- **The time limit.** One limit holds for the whole series, and at the limit the series is cancelled once, unless a piece waits to be sent or something outstanding ends a transaction (COMMIT, END, ROLLBACK, PREPARE TRANSACTION; in a script as a word anywhere): such a series is closed at the limit. The connection **stays** for a script, a batch whose Sync has gone out and a pipeline with every statement out and exactly one unanswered; otherwise it is closed after the cancel and the results that had come are given.
- **What the strike says.** The 57014 of the statement that was running is a `Fail.Timeout`, and so is every 57014 from the first unanswered statement on. What ends without an error from there on (a pipeline statement before the first 57014, the end of a batch or a script) is a `Timeout` with `mayHaveRun` true: never a success, and `finish()` is false. `mayHaveRun` is false only with positive evidence that nothing was kept.

The rule for each statement, the server's tag table and the state table are in [docs/DESIGN.md](docs/DESIGN.md).

## Load many rows with COPY

`copyRows` starts a COPY into the columns of a table, `newRow` gives a row to fill, `putRow` sends it, and **`copyEnd` is the only call that says that the rows are stored.**

<!-- program: 17 -->
```clever
package p17

import pgclient.*

fun load(db: &mut Pg, net: &mut Net, clock: &mut Clock): Bool {
  // one time limit for the whole COPY: here ten minutes
  db.timeoutOnce(600000u64)
  if (!db.copyRows(net, clock, pgTable(b"visits").column(b"id").column(b"page").column(b"seconds"))) { return false }
  var row = db.newRow()
  for (i in 0u64 until 100000u64) {
    row.int8(i.truncI64())
    row.text("/page/${i % 7u64}")
    row.float8(0.5f64)
    if (!db.putRow(net, clock, row)) { break }
  }
  db.copyEnd(net, clock)
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"CREATE TEMP TABLE visits (id int8, page text, seconds float8)", params())
    if (load(db, n, c)) { out.println("${db.affected()} rows are stored") }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
100000 rows are stored
```

- **One call for each column, in the order of `column()`.** `putRow` empties the row, so one is enough for all. The names are those of the catalog, `visits` and not `Visits`, and are quoted for you; `.schema(b"app")` says where the table is, and without it the search path decides.
- **A value must fit its column, and the client converts nothing.** The types are asked when the COPY starts. A value of another type is `Fail.Untyped`, a number too large for its column `Fail.Config`, and `err()` names the column.
- **What the server does to a value it does here too, as with `INSERT`:** it rounds to the digits of a `numeric(p,s)` or `timestamp(p)` and pads a `char(n)` with blanks. One thing is stricter: a value of more than 63 bytes for a `name` is refused (`42622`), where `INSERT` cuts it.

| in the row | columns that take it |
|---|---|
| `int4`, `int8` | `int2`, `int4`, `int8`, `oid`, `numeric` |
| `float4`; `float8` | only `real`; only `double precision` |
| `numeric("12.30")` | `numeric` |
| `text` | `text`, `varchar`, `char(n)`, `name`, `json`, `jsonb`; enums and text types of your own after `learnTypes()` |
| `bool`, `bytea`, `uuid`, `date`, `time`, `timestamp`, `timestamptz`, `interval` | only the type of that name |
| `int8Array`; `textArray`; `uuidArray` | lists of `int2`, `int4`, `int8`; of every type that `text` goes into, but `jsonb`; of `uuid`. No NULL elements, one dimension |
| `list(v) { w, x -> w.date(x) }`, `listOrNull`, `listFrom` | a list of any type of this table, also with NULL elements and up to six dimensions: see "Lists in a row", below |
| `range(v) { w, x -> w.date(x) }`, `rangeOrNull` | a range whose bounds have a type of this table; in the block of `list` a multirange, or a list of ranges |
| `composite { w -> w.int8(1i64); w.text("x") }`, `compositeOrNull`, `compositeNull` | a composite type of your own after `learnTypes()`, one call for each field: see "Composites in a row", below |
| `compositeList(v) { w, x -> .. }` | a list of such a type |
| `sqlNull()` | every column; most functions also take `null`, and `textOrNull`, `byteaOrNull`, `numericOrNull` a value that may be null. It counts as one column, like every other call |

- **A row that does not fit fails the whole COPY**, so that no row is lost unseen. To leave such rows out, ask before you send: `if (row.err().failed()) { row.clear() } else { db.putRow(net, clock, row) }`.
- **A column of another type** (`inet`, the row type of a table, a list of multiranges, a range whose bounds the row does not write, a list of one of them, `int2vector`) refuses `copyRows` and is named. Load it as text, with `copyFrom` below, or into a temporary table with a text column and then with `INSERT INTO .. SELECT x::inet ..`.
- **`xml` is such a type**, and so are a domain over it and a list of it. In binary, which typed rows use, the server reads a document in the encoding that the document names: with `encoding="ISO-8859-1"` in front, an `é` sent as UTF-8 would be stored as `Ã©`, without an error. As text it is stored as you gave it, whatever it names.
- **A text type with an input function of its own is refused too**, and so are a list of it and a domain over it, when `learnTypes()` finds that function to be another than that of `text`, `varchar`, `char` or `name`. A COPY in binary passes such a function by, and with it whatever it checks. `citext` has the one of `text`. Load it as text, with `copyFrom`; reading it and `params()` are as for the other text types.
- **An infinite `interval` is refused in typed rows.** Send it as text: with `copyFrom` and `infinity` in the text format, or with `text("infinity")` into a temporary table with a text column and then `INSERT INTO .. SELECT x::interval ..`. The reason, as far as we know it: servers before 17 have no such value, and a COPY in binary would hand them its bytes without a check. That was not tested here, only 17 was.
- **A row belongs to its COPY.** Take a new one with `newRow()` after each `copyRows`; a row of an earlier COPY or of another connection is `Fail.State`, and the COPY is given up.
- **A row is held in memory until `putRow`**, its largest one as long as you keep it, and while it grows for a moment about two and a half times its size (a row of 200 MB needed a heap of 480 MiB). A single value must be shorter than 1 GiB, or it is `Fail.TooLarge`. Whether a very long row fits a table is for the server to say.
- **It is about as fast as `\copy` of `psql` in binary from a file.** Measured with this version on ARM64, one million rows into a new unlogged table, `fsync` off, five rounds (median; the client on one core, the server on two):

| the row | `copyRows` | `\copy`, binary | `\copy`, text |
|---|---|---|---|
| `int8`, `int4`, `float8`, a text of 20 letters: 58 bytes | 0.16 s | 0.17 s | 0.22 s |
| ten columns, 177 bytes: `int8`, three texts (12, 9 and 60 letters), two `numeric`, `int4`, `timestamptz`, `bool`, `float8` | 0.39 and 0.43 s | 0.40 and 0.39 s | 0.64 and 0.63 s |

  The server is the limit there, so the ratio depends on your rows and your table; indexes, triggers and a table that is logged make the client's part smaller. The second row was measured twice.
- **A table or view with a rule `ON INSERT DO INSTEAD` refuses `copyRows`** (`0A000`), also when the rule has a condition. `copyFrom` loads such a table, for COPY passes rules by; a view it loads only when that has an `INSTEAD OF INSERT` trigger. The types are asked with an `INSERT` that is described and never run, so no trigger, default or sequence sees it. It has the lock of the COPY, and so a table cannot be exchanged for another of the same name while the COPY waits for somebody else's lock.
- **What remains:** another session that puts a table of the same name in this one's place, earlier on the search path or by renaming a schema, in the moment between two messages that the server reads one after the other. If its column has another type of the same length, such as `timestamptz` for `timestamp`, the value is stored as another one, without an error. Do not exchange tables in that way while they are loaded.
- `copySent()` is the number of rows that `putRow` took.

### Lists in a row

`list` writes a list of any type that the row takes as a single value. The block gets a row `w` of its own and one element, and writes that element with one call, as for a column of the element's type.

<!-- program: 21 -->
```clever
package p21

import pgclient.*

data Trip(val id: I64, val days: Buf<PgDate>, val temps: Buf<F64?>, val seats: Buf<Buf<I64>>)

fun trip(id: I64, from: I32, n: U64): Trip {
  var days = Buf<PgDate>()
  for (i in 0u64 until n) { days.push(PgDate(from + i.truncI32())) }
  var temps = Buf<F64?>()
  temps.push(21.5f64)
  temps.push(null)
  var seats = Buf<Buf<I64>>()
  for (i in 0u64 until 2u64) {
    var line = Buf<I64>()
    line.push(id)
    line.push(id + 1i64)
    seats.push(line)
  }
  Trip(id, days, temps, seats)
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  var trips = Buf<Trip>()
  trips.push(trip(1i64, 9000i32, 2u64))
  trips.push(trip(2i64, 9100i32, 0u64))
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"CREATE TEMP TABLE trips (id int8, days date[], temps float8[], seats int4[])", params())
    if (db.copyRows(n, c, pgTable(b"trips").column(b"id").column(b"days").column(b"temps").column(b"seats"))) {
      var row = db.newRow()
      for (t in trips) {
        row.int8(t.id)
        row.list(t.days) { w, d -> w.date(d) }
        // NULL elements: a Buf of values that may be null
        row.list(t.temps) { w, x -> w.float8(x ?: null) }
        // two dimensions: a list in the list
        row.list(t.seats) { w, line -> w.listOrNull(line) { z, s -> z.int8(s) } }
        // a row that does not fit is left out, and said
        if (row.err().failed()) {
          out.println(row.err().describe())
          row.clear()
        } else { db.putRow(n, c, row) }
      }
      db.copyEnd(n, c)
    }
    if (db.ok() && db.one(n, c, b"SELECT string_agg(trips::text, chr(10) ORDER BY id) FROM trips", params())) { out.println(db.text(0u64)) }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
(1,"{2024-08-22,2024-08-23}","{21.5,NULL}","{{1,2},{1,2}}")
(2,{},"{21.5,NULL}","{{2,3},{2,3}}")
```

- **The rules are those of `list` in `params()`**: the block is called once more, first, with null, and writes one value then too, whose type is looked at and which is not stored; `listOrNull(v)` takes a `Buf` that may be null, for a NULL list; a list in the block is one more dimension, up to six, with lines
  of equal length; `listFrom(0i64, v) { .. }` sets the first index.
- **The same types go here as in `params()`**, and no list costs a question: the server has said the type of each column when the COPY started. Whole numbers and `numeric` fit every column of numbers that holds them, which in `params()` is left to the server's casts.
- **An element must fit as a single value must.** `w.timestamp(x)` for a `timestamptz[]`, or 2147483648 for an `int4[]`, breaks the row. So does a block that writes no value, or two. `row.err()` names the column, the element, its type and what was given: `column 2 (days): the elements are date: text() does not go there (for null, with which it is called first)`.
- **Ranges** go in the same way: `w.range(r) { w, x -> w.date(x) }` for a range, and `w.list(rs) { w, r -> w.rangeOrNull(r) { w, x -> w.date(x) } }` for a multirange or a list of ranges. A bound must fit as a single value of its type must; the message then names the column and the bound. A range of your own needs `learnTypes()` before `copyRows`.
- **For numbers, texts and uuids without a NULL** `int8Array`, `textArray` and `uuidArray` do the same with less work, also as a line in the block of `list`.
- **A column that is a list does not say how many dimensions it has**; PostgreSQL does not hold it to `int4[][]` either, and stores what comes.

### Composites in a row

After `learnTypes()` a column whose type is a composite of your own takes one call for each field, in the order of the type. With `CREATE TYPE pt AS (a int8, b text)`:

```clever
w.composite { q -> q.int8(7i64); q.text("seven") }                    // a column of the type pt
w.compositeOrNull(maybe) { q, v -> q.int8(v.a); q.text(v.b) }         // null is NULL
w.compositeList(points) { q, v -> q.int8(v.a); q.text(v.b) }          // a pt[]
w.composite { q -> q.composite { z -> z.int8(1i64); z.text("x") }; q.int4(2i32) }   // a pt inside another type
```

- **A field takes what a column of its type takes**, by the table above: a whole number goes into every width that holds it. It goes inside lists, ranges, domains and other composites too. The block must write every field, no more and no fewer; `row.err()` names the column, the field and its type: `column 1 (c): the field 2 is text: a whole number does not go there`.
- **A field of a type that typed rows do not write** (`inet`, the row of a table) does not stop `copyRows`: it takes `sqlNull()`, and every other value for it breaks the row. For another value load the column as text with `copyFrom`.
- **When the type is altered, no row is stored**, whether that was before the COPY or while it ran, and also when the change was taken back. The client has a small statement of its own behind the last row for that, in the same flight, so there is no round trip more: about 40 us for a COPY with a type of five fields, whatever the number of rows (on the loopback interface). **Often you hear of it only from `copyEnd()`**, after all rows have travelled: `Fail.Untyped` with `mayHaveRun` false. But the server may refuse a value before that, because a field was added or became another type: `Fail.Server`, mostly with the SQLSTATE `42804`, and that can already be `putRow()`. So do not look for `Fail.Untyped` alone. In both cases call `learnTypes()` and repeat the COPY; in a transaction `rollback()` comes first, and in a pool that learns the types give the connection back, and repeat it on the next one. That holds for rows whose composites are all NULL too. A COPY without a row passes.
- **It needs what composites as parameters need**: the right to call the server's `currtid2()` and to read `pg_attribute`. Without it `copyRows` refuses such a column before the first row. What is refused though the values would be right, and what is not noticed, is as there ("Composite types as parameters").
- **At most 200 different composite types** go in the columns of one COPY, those inside others counted. More is `Fail.Config` from `copyRows`.

### Text, CSV or binary of your own

`copyFrom` starts a `COPY .. FROM STDIN` that you write yourself, and `put` gives it bytes. They are what the statement asks for: without options, one line for a row and a tab between the columns.

<!-- program: 16 -->
```clever
package p16

import pgclient.*

fun load(db: &mut Pg, net: &mut Net, clock: &mut Clock, title: &Bytes): Bool {
  // one time limit for the whole COPY: here ten minutes
  db.timeoutOnce(600000u64)
  if (!db.copyFrom(net, clock, b"COPY visits (id, page, title) FROM STDIN")) { return false }
  for (i in 0u64 until 100000u64) {
    val row = "$i\t/page/${i % 7u64}\t"
    db.put(net, clock, row.utf8)
    db.put(net, clock, pgCopyField(title))
    if (!db.put(net, clock, b"\n")) { break }
  }
  db.copyEnd(net, clock)
}

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    db.exec(n, c, b"CREATE TEMP TABLE visits (id int8, page text, title text)", params())
    if (load(db, n, c, b"a tab\tand a \\")) { out.println("${db.affected()} rows are stored") }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
100000 rows are stored
```

### What holds for both

- **One time limit counts for the whole COPY**, up to the end of `copyEnd`: 30 s unless told otherwise. It counts the time in which the client waits for the server or the network, not the program's own. Say `timeoutOnce()` with a generous number before the COPY, as above. When the limit strikes before `copyEnd` has sent the end, nothing is stored; behind it `mayHaveRun` says whether that is certain. `NO_LIMIT` is a bad choice: when the network is lost without a word the program hangs for ever.
- **`pgCopyField` writes one field of the text format**: a tab, a newline or a backslash in a value would otherwise break the row or change it. Use it for every text that you did not write yourself, and only for the format without options. NULL is `\N`, written without it. A line that is only `\.` ends the data, and the rows behind it are left out without an error.
- **`put` takes pieces of any size** and copies them; it sends when 64 KiB are together. So a refused row shows some calls later, at the latest in `copyEnd`. Once a COPY has failed, `put` and `copyEnd` stay false.
- **`copyStop()` gives up**: nothing is stored, and the connection can go on. In a transaction the block has failed then, as after every error.
- **Meanwhile the connection does nothing else.** Every other call is `Fail.Busy`. If the program looks at it with `err()` the COPY goes on; if not, the next `put` or `copyEnd` is false and nothing is stored. `rollback()`, `close()` and the end of a block end an open COPY, and nothing of it is stored; the last two say so with `Fail.State`.

| the call | returned | then you know |
|---|---|---|
| `copyRows()`, `copyFrom()` | true | the server waits for the rows |
| | false | `err()` says why, and `copyEnd()` will be false too |
| `putRow()`, `put()` | true | the row, or the bytes, were taken, nothing more |
| `copyEnd()` | true | every row was taken without an error; outside a transaction they are stored, in one with `commit()` |
| | false | nothing is stored when `mayHaveRun` is false; when it is true (the connection was lost, or the limit struck, behind the end of the data) it is not known: look into the table. A getter that did not fit, called during the COPY and not looked at, also says true (`Fail.Decode`), and nothing is stored |
| `copyStop()` | true | nothing is stored, and the connection works |

- **It is all rows or none**, whatever goes wrong. What a trigger did outside the database (a file, `dblink`) and the numbers a sequence has given stay, as with INSERT.
- **`copyEnd()` true does not say that each line became a row.** A `WHERE`, `ON_ERROR ignore` or a trigger can leave some out without an error: `affected()` is the number of rows stored. `copySent()` is the number of bytes given.
- **Do not pause between two `put`.** The transaction is open and holds the table's lock, and while the server waits for data neither a cancel nor `statement_timeout` ends it: both strike only when the next bytes reach it (`put` gathers small pieces, so that can be a later call). Have the rows ready before `copyFrom`.
- **What COPY does not do as INSERT does.** It refuses a table with row security for a role that is subject to it (`0A000`). It takes the given value for an identity column that is `GENERATED ALWAYS`, and the sequence does not follow, so that a later INSERT can meet a unique violation. Rules are not run, triggers are (`copyRows` refuses a table with a rule `DO INSTEAD`, see above). It knows no `ON CONFLICT` and no `RETURNING`: copy into a temporary table and then `INSERT INTO .. SELECT .. ON CONFLICT ..`, both in one `transaction()`.
- **Only `COPY .. FROM STDIN`.** `copyFrom` refuses a statement whose first word is not COPY before it sends anything. A `COPY .. TO STDOUT` (that is for `copyTo`) or a COPY of a file on the server is `Fail.Config` and costs the connection, and nothing is stored in the database; `mayHaveRun` is true when a file or a program may have been written or run, also when the connection is lost, the limit strikes or the program fails, and also inside a transaction. The client goes by the words TO and PROGRAM in the text: a `COPY .. FROM STDIN` with a column called `to` says true as well when it fails before the server has asked for the rows, and nothing is stored then.
- **A commit that waits for a synchronous standby.** When the server ends the session during that wait, PostgreSQL 17 has already committed and gives the client no reason, only the end of the connection: `Fail.Closed` without an SQLSTATE, `mayHaveRun` true, and the rows are stored.
- **Behind PgBouncer** in transaction mode, 1.26.2 or later is the one to use for COPY. It was tested, for bytes and typed rows: outside a transaction with twelve clients at once on three connections to the server, with values of up to 900,000 letters, refused rows, and clients that leave or are killed in the middle; and inside transactions. Its change log says that COPY outside a transaction works in that mode since 1.26.0, and that before 1.26.2 a server connection could go back to its pool in the middle of a large message, so that the rest reached another session. With 1.24.1 COPY was tested inside transactions.
- **A copy of the connection** (`share()`) that calls `put` or `putRow` takes the COPY over. The other copy is of no use from then on: each of its calls is false, also after `err()`, and only the copy that took over can say with `copyEnd` that the rows are stored.
- In tasks: `copyRowsAsync`, `putRowAsync`, `copyFromAsync`, `putAsync`, `copyEndAsync`, `copyStopAsync`. In a pool: with `take`, `use` or `transaction`; a connection that is given back with a COPY open is closed.

## Write a table or a query out with COPY

`copyTo` starts a `COPY .. TO STDOUT` that you write yourself. What the server sends is read like the result of `query()` with one column of bytes: `next()`, then `lend(0)`, and **`ok()` behind the last piece says whether that was all.**

<!-- program: 18 -->
```clever
package p18

import pgclient.*

// true only when the file holds the whole table. It is written under another name first: what `path` held before stays until then
partial fun save(db: &mut Pg, net: &mut Net, clock: &mut Clock, fs: &mut Fs, path: &Bytes): Bool {
  // one time limit for the whole COPY: here ten minutes
  db.timeoutOnce(600000u64)
  if (!db.copyTo(net, clock, b"COPY visits TO STDOUT (FORMAT csv, HEADER)")) { return false }
  val part = b"visits.part"
  val file = fs.open(part, 1u64)
  var written = file != 0u64
  while (written && db.next(net, clock)) {
    db.lend(0u64) { piece -> written = fs.write(file, piece) == piece.len }
  }
  // the disk is full, say: the server need not send the rest
  if (!written) { db.copyStop(net, clock) }
  // close() answers 0 when it is well. An error can come behind any number of good pieces
  if (file != 0u64 && fs.close(file) != 0u64) { written = false }
  if (written && db.ok() && fs.rename(part, path) == 0u64) { return true }
  if (file != 0u64) { fs.remove(part) }
  false
}

// `while` makes a function partial, and a block of pgWith() cannot call one: so pgConnect(), err() and close()
partial fun main(io: Io): U8 {
  val (out, _, _, fs, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  var db = pgConnect(net, rng, clock, options, password)
  db.exec(net, clock, b"CREATE TEMP TABLE visits AS SELECT g AS id, '/page/' || g % 7 AS page FROM generate_series(1, 100000) g", params())
  val saved = save(db, net, clock, fs, b"visits.csv")
  if (saved) {
    out.println("${db.affected()} rows are written")
  } else {
    out.println("there is no new file")
  }
  val e = db.err()
  if (e.failed()) { out.println(e.describe()) }
  if (!db.close(net) || e.failed() || !saved) { return 1u8 }
  0u8
}
```

```text
100000 rows are written
```

- **Everything was read when `next()` has become false and `ok()` is true, with no `skip()` or `copyStop()` before.** What was written before a failure is not the table: a row can fail after gigabytes of good ones, and a CSV that ends too early looks like a whole one. So give the file its name only then. If nobody asks, the next call is refused with that failure, and `pgWith` and `close()` report it.
- **One time limit counts for the whole COPY**, as for loading: 30 s unless told otherwise, only the time in which the client waits, not the program's own. Say `timeoutOnce()` with a generous number before `copyTo`, as above.
- **A piece is what the server sends, and nobody promises what that is.** From PostgreSQL 17 it is one row with its line end; the header of a CSV is a piece, and in binary the end mark is one too. So put the pieces together as they come, and do not count them or take one for a row: `affected()` is the number of rows, behind the end. Most pieces are small, so gather some before you write them: for the rows of 43 bytes below, a file written in blocks of 64 KiB took 0.16 s, and 0.24 s when every piece was written by itself.
- **`lend(0)` lends the bytes, `bytes(0)` copies them.** They are what the statement asks for: text with tabs, CSV or binary, in UTF-8. Other getters do not fit (`Fail.Decode`). For values and not text, `query()` is as fast and has the getters.
- **It is about as fast as `\copy .. to` of `psql`.** Measured with this version on ARM64, one million rows of an unlogged table into a file in memory, over the loopback interface, five rounds (median; the client on one core, the server on two; blocks of 64 KiB). The rows are those of the table under "Load many rows with COPY":

| the row | `copyTo`, binary | `\copy`, binary | `copyTo`, text | `\copy`, text | `query()`, every value read |
|---|---|---|---|---|---|
| four columns: 58 bytes in binary, 43 as text | 0.15 s | 0.17 s | 0.16 s | 0.16 s | 0.16 s |
| ten columns: 177 bytes in binary, 143 as text | 0.42 s | 0.42 s | 0.42 s | 0.45 s | 0.37 s |

- **Memory:** one receive buffer, whatever the number of rows, also when the program is slow; the server waits then. A row must fit `maxMessage` (16 MiB unless told otherwise), or the connection is closed with `Fail.TooLarge`. In text and CSV a `bytea` takes twice its size.
- **To leave early,** there are two ways:

| the call | what it does | how long | what became of the statement |
|---|---|---|---|
| `skip()` | reads the rest and drops it | as long as reading it: here 0.16 s for a rest of 43 MB, 1.3 s for one of 430 MB | true, when it was called with the COPY open: it has worked. As after `query()`, it is also true when nothing is open and no failure waits for `err()` |
| `copyStop()` | sends a cancel, and reads what is on its way | here less than 1 ms, with 43 MB to come as with 430. Over a network: a new connection for the cancel, and what is on its way | true does not say: see below |

  So `skip()` for a small rest or a statement that is to work, `copyStop()` for a large one.
- **`copyStop()` says two things that differ.** After `copyFrom` and `copyRows` it means that nothing is stored. After `copyTo` its true means only: the reading has ended, and the connection works. Mostly the cancel has undone what the statement did, but a `COPY (INSERT .. RETURNING ..) TO STDOUT` can have finished before the cancel came, and then its rows are stored; no call tells you which it was, and `err()` has no failure. When that matters, start it behind `begin()` and end with `rollback()`, which undoes it for certain, or read to the end. In a transaction the block counts as failed after `copyStop()`, as after every error.
- **When the cancel does not get through** (a firewall, a pooler that drops it, a server that does not stop), `copyStop()` is false after `cancelGrace` (2 s) at the latest: the connection is closed, `err()` is `Fail.Closed` and says so, and outside a transaction its `mayHaveRun` is true. With `cancelGrace(0)` there are no cancels, and it reads the rest. `rollback()` and the end of a `transaction()` give an open COPY up in the same way, within the same time; `close()`, the end of `pgWith` and of a pool's `use` close the connection.
- **While it is open the server is in a transaction,** and a program that reads slowly keeps it and its snapshot open: vacuum cannot remove what other sessions have deleted since, and an `ALTER TABLE` on what it reads waits. The time limit does not end that, for it counts only the waits of the client; a cancel or `statement_timeout` ends it at once while the network still takes data, and when the server waits for the program to read, either at once or only when the program reads on. What was sent before comes all the same, and 57014 behind it.
- **The other calls:** any that sends something is `Fail.Busy`. If the program looks at it with `err()` the COPY goes on; if not, the next `next()` is false and the rest is dropped, as with `query()`, and `mayHaveRun` speaks of the COPY too.

| the call | returned | then you know |
|---|---|---|
| `copyTo()` | true | the server sends, nothing more |
| | false | `err()` says why |
| `next()` | true | here is a piece |
| | false | it is over: `ok()` true is the end, all of it; `ok()` false is a failure, and `err()` says which |

- **`mayHaveRun` is that of `query()`:** after an error of the server among the pieces false, and what the statement did is undone; true when the connection was lost, for a `COPY (DELETE .. RETURNING ..) TO STDOUT` is kept without another word from the client.
- **Only `COPY .. TO STDOUT`.** Another first word is refused before anything is sent. A `COPY .. FROM STDIN` is given up at once, with nothing stored. A COPY of a file or a program on the server sends nothing to read: `Fail.Config`, the connection is closed, and nothing is stored in the database; `mayHaveRun` is true when a file may have been written or a program run, also inside a transaction. In `query()`, `exec()` and the calls for many statements a `COPY .. TO STDOUT` ends the connection, and the failure names `copyTo()`.
- In tasks: `copyToAsync`, with `nextAsync`, `skipAsync` and `copyStopAsync`.

## A pool

A login takes some milliseconds and a process of the server, so a program that has many short things to do keeps a few connections and hands them round. A pool does that, and with these calls nothing has to be given back:

<!-- program: 14 -->
```clever
package p14

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val password = args.env(b"PGPASSWORD") ?: b""
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  // makes the pool; the first call logs in
  val pool = pgPool(net, rng, poolOptions(options).max(4u64), password)

  // statements that belong together: all of them, or none
  val e = pool.transaction(net, clock) { db, n, c ->
    db.exec(n, c, b"UPDATE accounts SET balance = balance - 5 WHERE id = 1", params()) &&
      db.exec(n, c, b"UPDATE accounts SET balance = balance + 5 WHERE id = 2", params())
  }
  if (e.failed()) { out.println("nothing was moved: ${e.describe()}") } else { out.println("moved") }

  // one statement
  var r = pool.one(net, clock, b"SELECT 'hello, ' || current_user", params())
  if (r.ok()) { out.println(r.text(0u64)) }

  var a = pool.maybe(net, clock, b"SELECT balance FROM accounts WHERE id = $1", params().int8(999i64))
  if (a.ok() && !a.found()) { out.println("there is no account 999") }

  pool.shut(net, clock, 1000u64)
  if (e.failed()) { 1u8 } else { 0u8 }
}
```

```text
moved
hello, app
there is no account 999
```

| | |
|---|---|
| `pool.one(net, clock, sql, params)` | one statement with exactly one row |
| `pool.maybe(..)` | at most one row; `found()` says whether there is one |
| `pool.exec(..)` | a statement whose rows, if any, are dropped; `affected()` |
| `pool.transaction(net, clock) { db, n, c -> .. }` | several statements in one transaction |
| `pool.use(net, clock) { db, n, c -> .. }` | several statements on one connection |

- **`one`, `maybe` and `exec` answer with a value of their own**: the row, `affected()`, `notice()`, `ok()` and `err()` stay for as long as you keep it, and the connection is back in the pool already. A failure to get a connection is in `err()` too. A statement on the answer is refused, for it has no connection. In a task: `oneAsync`, `maybeAsync`, `execAsync`.
- **Each of these calls may have another connection.** So `BEGIN`, `COMMIT`, `ROLLBACK`, `SAVEPOINT` and the like are refused there with `Fail.Config`, and nothing is sent (`COMMIT PREPARED` and `ROLLBACK PREPARED` run on any connection and are let through; `PREPARE TRANSACTION` is not). A setting, a temporary table or a lock of one call is not there in the next. What belongs together goes into `transaction` or `use`.
- **`transaction` answers with a `PgError`**, and it is none only when the server has taken the COMMIT. The rules are those of `db.transaction` (above). A block that returned `false` though nothing failed is `Fail.Aborted`, "the block returned false: the transaction was rolled back", with `mayHaveRun` false and not retryable. `db.transaction` answers `false` with `db.ok()` true there; the pool's form has no connection to ask, the failure is its only answer, and none would read as a commit. A failure in the block stays the answer, also when the block has looked at it, and when the ROLLBACK fails too. It never runs the block again by itself; do that when `e.isRetryable()`, as in program 7, and never when `e.mayHaveRun`.
- **`use` answers with a failure that nobody looked at**, or with `State` for a transaction or a result left open. **What it says is about the whole block, not the last statement**: `mayHaveRun` is true, and `isRetryable()` false, when anything in the block may be stored. Whatever ran outside a transaction counts, a `SELECT` too, for the client cannot know what it called. A block that you want to run again belongs into `transaction`; a `db.transaction` alone in a `use` keeps its 40001 retryable. A `BEGIN` sent as text (`db.exec` with `BEGIN`) counts as something that ran, so a 40001 behind it is not retryable here, though nothing is stored; with `begin()` or `transaction()` it is.
- **On every way out of the block the connection goes back**, or it is closed when it is not at rest. `db` belongs to the pool: do not keep it, do not give it back in the block, do not put another connection in its place, and do not use a copy of it; a copy that was used costs the connection, and the answer says so.
- **In a block use `db`, not `pool`.** `pool.one` in a block takes a second connection, which is not in your transaction; and when every connection is in such a block, all of them wait for one until `wait` is over. The same holds for tasks that call `oneAsync` between `takeAsync` and `give`.
- **`transaction` and `use` hold their thread** and have no suspended form. In a task take the connection yourself, as below.

### Taking and giving yourself

`take` a connection, use it, `give` it back. This is for tasks and for work that does not fit into a block. The mistake to avoid is a `return` between the two: a connection that is not given back is lost to the pool.

<!-- program: 12 -->
```clever
package p12

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val password = args.env(b"PGPASSWORD") ?: b""
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  // makes the pool; the first take() logs in
  val pool = pgPool(net, rng, poolOptions(options).max(4u64), password)

  var db = pool.take(net, clock)
  if (db.one(net, clock, b"SELECT 'hello, ' || current_user", params())) { out.println(db.text(0u64)) }
  // give() says what went wrong and was not looked at: no connection, a statement that failed
  val e = pool.give(net, clock, db)
  if (e.failed()) { out.println("no answer: ${e.describe()}") }

  val left = pool.shut(net, clock, 1000u64)
  out.println("$left connections are still out")
  if (e.failed()) { 1u8 } else { 0u8 }
}
```

```text
hello, app
0 connections are still out
```

`take` always answers. When there is no connection (`wait` is over, the server is away, the password is wrong, the pool is shut) the `Pg` holds the failure: `db.ok()` is false, each call on it fails, `db.err()` says why, and `give` takes it like any other. So the same three lines are right in every case, and `give` belongs behind every `take`.

**`give` speaks for the last failure only, not for all that was done since the `take`**, as `err()` does and unlike `use`: after an `INSERT` by itself, a statement that fails with 40001 and a `give`, the answer can be retryable although the `INSERT` is stored. Work that you want to repeat belongs into one transaction (`db.transaction`, or `begin()` and `commit()`), and the answer to look at is that transaction's. In a task `begin()` and `commitAsync()` are the only form.

**The options**, `poolOptions(options)` and then:

| | |
|---|---|
| `max(n)` | connections at the most, 1 to 64; 10 unless told otherwise |
| `wait(ms)` | how long a `take` lasts at the most, whatever it does: wait in line, log in, read the answer to a reset. 1 ms to one day; 5,000 unless told otherwise. It must be longer than a login needs, see below |
| `reset(..)` | `PgReset.Always` (the default) or `Never`, see below |
| `life(ms)` | how old a connection gets: 1 ms to 365 days, or `NO_LIMIT` for never; one hour unless told otherwise. See "A pool that runs for long" |
| `learnTypes()` | each connection learns the types of your database (enums, `citext`, domains, ranges, composites) when it is opened, see below; off unless told |

- **Who asks first is served first**, blocking or suspended. At most 256 wait; the next one gets `Fail.Busy` at once. At most two logins run at the same time, so a burst on a pool that is still empty meets the limit early: with `max(64)` and 320 tasks at the same moment, those behind the line of 256 are refused while the first logins are under way.
- **`wait` must be longer than a login needs.** With `scram()` that is, beside the round trips, the server's count of iterations divided by 250, in milliseconds: 17 ms for the 4,096 of PostgreSQL, 400 ms for 100,000, 4 s for 1,000,000. A `take` that comes to log in with less time left than that ends at once, and does not wait for a connection that comes back. With such a `wait` every one of these `take`s is a login at the server that comes to nothing.
- **After a failed login** nobody tries again for a short time (33 to 67 ms, twice as long after each further failure, 2.1 s at the most; 1 s when the server refused the password, the role, the database or a right). A login that ends because the `take` had no more time for it (with `scram()` it needs 17 ms at the least) says nothing of the server: that `take` gets a `Fail.Timeout`, and nobody pauses. When no connection is open and none can be opened in time, a `take` fails at once and does not wait for nothing. Of those who are in line already only the first one learns it at once; one behind him with a shorter time learns it when his time is over, as a `Fail.Timeout`.
- **The password** is kept in the pool as bytes, 256 at the most: a longer one is refused by every `take` with `Fail.Config`, and never cut. `setPassword` replaces it and `shut` erases it. In between whoever can read the memory of the process can read it; the client erases every other copy that it makes.
- **Handles.** A pool holds three of the system's handles for itself, two for each connection, and one for each place in the line that was ever used at the same time (320 at the most, and one more for `tend`), until `shut`. When there is none left for a place in the line, that task looks every 5 ms and is served all the same.
- **`shut(net, clock, ms)`** ends the pool, see "The end of a pool".
- **Types of your own.** Without `learnTypes()` among the options, what a user learned with `db.learnTypes(..)` ends with his `give`: otherwise it would depend on the connection you happen to get whether `text()` can read an enum. So turn the option on, or call it after each `take`, or write `::text` in the SQL. With the option each login asks for the types once, within the time of the `take` that opens the connection; if that fails, the login has failed. What a user learns himself ends with his `give` here too: the connection learns once more before the next one gets it, so that a type he made or altered in a transaction and rolled back is nobody else's.
  **A type that is made later** is refused once, and then known (while the connections learn one after the other, another one can still refuse it once): when a user meets a type that his connection has not learned, `give` tells the pool, and every connection learns again at its next `take`, once, within the time of that `take`. In an answer of `pool.one` and its like the pool finds such a type itself, also when you do not read it: in the columns, and inside records and lists of records (the first 1,000 of them), not inside ranges. Built-in types are never asked for. A type that is not found then (the row of a table, `hstore`) does not make the pool learn again
  for 30 seconds, and between two such rounds lies at least one second. The pool remembers 64 such types. While all 64 places are taken, no further type is asked for until one of them is free, so with that many a type made later can stay refused for up to 30 seconds. If a connection cannot learn again it is closed, and its taker gets another or, when the login fails as well, the failure.
  **When the server behind a pooler was exchanged**, the first call that sends a value of a type of your own is refused with nothing run ([behind a pooler](#connect-read-rows)). Give the connection back and repeat the call: the pool makes every connection learn again before it is lent, without a new login. A connection that was lent already, or is lent within the second between two such rounds, still has the old types, so each can be refused once. A program that only reads meets no such refusal, and a value inside a record, a list or a range can be read wrong until then: open a new pool when you know of the switch.
  **When a composite type is altered and the program already writes its new form**, the client refuses the value by the old fields that the connection learned, before anything of it is sent ("the composite has 2 fields, and its block writes more"), and in this version the pool does not notice that: it stays so on every connection that stands, until its `life()` is over, an hour unless told otherwise. Take a connection (`take` or `use`) and call `learnTypes()` on it, after a `copyRows` in a transaction behind a `rollback()`; then the value goes there. The other connections do not learn from it: do the same on each, or open a new pool. A program that still writes the old form needs none of this: the server or the client's check refuses that, and the pool learns again by itself, but for a field that became a domain over `text` or `jsonb`: there the same way out helps.

### A pool that runs for long

- **No connection gets older than `life`** in the pool, one hour unless told otherwise. So a change at the server (a setting of the role, a new address behind the name, memory that a session has gathered) reaches every connection in the end. Each one ends at a moment of its own in the last eighth of that time, so that connections made together do not all end together. It is closed when it comes back or before it is lent, never in a user's hands: whoever keeps a connection longer than that keeps it. The user whose connection is closed at `give` hears nothing of it, for nothing has failed. The clock for this and for the rest below cannot be set, and on Linux it stands still while the machine is suspended: that time does not count.
- **One that has rested for a second is asked before it is lent**, with an empty query, one round trip (22 microseconds where the server is on the same machine). A connection whose session was ended, or whose server was restarted, is found by a look at the socket or by the question, and the `take` goes on with another one or with a new login. The question has a second for its answer, and never more than half of what is left of `wait`, whatever `timeout` or `statement_timeout` say; so give `wait` room for several round trips. When less than 2 ms of `wait` are left, as always with a `wait` of 2 ms or less, there is no time for a question, and the connection is lent after the look at its socket alone. Who meets a server that does not answer (a firewall or a proxy that drops everything without a word) closes that connection and logs in, when `max` allows it, and does not try the next one, which probably lies behind the same silence. Nothing of yours is on its way at that time, so nothing of yours is ever sent twice. A connection that rested for less than a second is lent without a question; when it dies in that second, your first statement fails and says so.
- **`log_statement = 'all'`** writes a line for each question, with an empty statement, and for each reset, with `DISCARD ALL`.
- **A pool has no thread of its own.** What rests is looked at when somebody calls the pool: each `give` also closes one connection that rests and is too old. In a pool that nobody calls, the connections stay open past their age until the next call or `shut`, and a firewall may forget them. When that matters, leave `tend` running:

<!-- program: 15 -->
```clever
package p15

import pgclient.*

suspend fun tender(pool: &PgPool, net0: Net, clock0: Clock) {
  var net = net0
  var clock = clock0
  // comes back when the pool is shut
  pool.tendAsync(net, clock)
}

suspend fun main(io: Io): U8 {
  val (out, _, _, _, clock0, rng0, net0, args) = io
  var net = net0
  var clock = clock0
  var rng = rng0
  val password = args.env(b"PGPASSWORD") ?: b""
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  // a connection lives for half an hour at the most
  val pool = pgPool(net, rng, poolOptions(options).max(4u64).life(1800000u64), password)
  scope {
    val (n1, r1) = net.split()
    val (c1, q1) = clock.split()
    net = r1
    clock = q1
    spawn { tender(pool, n1, c1) }

    // here the program does its work
    var a = pool.oneAsync(net, clock, b"SELECT 6 * 7", params())
    if (a.ok()) { out.println("the answer is ${a.int8(0u64)}") }

    val f = pool.figures(clock)
    out.println("${f.open} open, ${f.resting} at rest, ${f.logins} login, ${f.failedLogins} failed")
    pool.shutAsync(net, clock, 1000u64)
  }
  0u8
}
```

```text
the answer is 42
1 open, 1 at rest, 1 login, 0 failed
```

- **`tend(net, clock)`** and `tendAsync` run until the pool is shut. They close what rests and is too old, ask each connection that was not heard for 30 seconds, and sleep in between. One call is enough; a second one returns at once. They open nothing: the pool logs in when somebody needs a connection. While it asks, nobody can have that connection, so it waits for the answer for half of `wait` and for a second at the most (and for 2 ms at least); a server that needs longer counts as silent. `tend` holds its thread, `tendAsync` is for a task.
- **`setPassword(net, clock, password)`** is for a password that changes while the program runs. Every login from now on uses the new one; the connections that are open stay open, as the server leaves them. The old one is erased. It answers with a `PgError`: `Fail.Config` for more than 256 bytes, and the pool keeps the one it has; `Fail.State` when the pool is shut. It ends the pause after a refused login, and the old password does no harm any more: a `take` that still has time is not refused because of it, but tries again with the new one, also when its login was under way or when it asks in the middle of the change. Whose own login was refused keeps his place in line; who was sent away because of another's refusal stands at its end again.
- **`figures(clock)`** says how the pool is doing. It costs one look at the pool's own numbers, and no connection:

| | |
|---|---|
| `open`, `resting`, `out`, `opening`, `waiting` | now: connections open, of these at rest and in use; logins under way; tasks in line |
| `logins`, `failedLogins` | since the start: logins that went well, and that did not; also one for which no time was left, so that nothing was sent |
| `tooOld`, `dead`, `silent`, `left`, `byShut` | since the start, connections closed: at the end of their age; found dead before they were lent; without an answer to a question or a reset; given back in no state to rest (an open transaction, closed by the user); by `shut` |
| `timeouts` | since the start: `take`s whose own time (`wait`) ended before they had a connection. One that got its `Fail.Timeout` from its login, because `connectTimeout` was over or too short, counts in `failedLogins` and not here |
| `longestWaitMs`, `longestOutMs` | the longest time that somebody stood in the line, since the start; how long the longest one is out now |

`open` is always `logins` less the five reasons together. A `silent` that grows says that something between the program and the server drops connections; a `longestOutMs` that grows, that somebody did not give one back.

### The end of a pool

`shut(net, clock, ms)` gives nothing out any more, erases the password, tells all who wait (`Fail.State`), ends `tend`, closes what rests, and waits up to `ms` for the connections that are out and for the logins and questions that are under way. The answer is how many are still out; 0 means that every connection and every handle of the pool is closed.

- **A connection that is out is not taken from its user.** He can use it to the end; it is closed when he gives it back, also when `shut` has returned long before. A connection that is never given back stays open, and with it the handles that the pool has for itself. Call `shut` again to learn whether all have come back and to close them.
- **It may be called twice, and from two tasks at once.** Each call waits for the same end, for as long as its own `ms` says.
- **A `take` that is logging in, or is asking a connection, when the pool is shut** comes to its end: what it opened is closed, and it answers `Fail.State`.
- **A `take`, a call or a `tend` after `shut`** gets its answer at once, without a connection. `figures` still answers.
### In tasks

`takeAsync`, `tendAsync` and `shutAsync` are the suspended forms, as in "Suspended calls, for tasks"; `give` never waits for the server and has one form. A pool is lent to the tasks, a connection is not: each task takes its own.

<!-- program: 13 -->
```clever
package p13

import pgclient.*

suspend fun work(pool: &PgPool, net0: Net, clock0: Clock, sum: &Atomic<U64>, id: U64) {
  var net = net0
  var clock = clock0
  var db = pool.takeAsync(net, clock)
  if (db.oneAsync(net, clock, b"SELECT $1 * 2", params().int8(id.truncI64()))) {
    sum.fetchAdd(db.int8(0u64).truncU64())
  }
  pool.give(net, clock, db)
}

suspend fun main(io: Io): U8 {
  val (out, _, _, _, clock0, rng0, net0, args) = io
  var net = net0
  var clock = clock0
  var rng = rng0
  val password = args.env(b"PGPASSWORD") ?: b""
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val pool = pgPool(net, rng, poolOptions(options).max(4u64), password)
  val sum = Atomic<U64>(0u64)
  // a hundred tasks, four connections
  scope {
    for (i in 1u64 until 101u64) {
      val (n1, r1) = net.split()
      val (c1, q1) = clock.split()
      net = r1
      clock = q1
      spawn { work(pool, n1, c1, sum, i) }
    }
  }
  pool.shutAsync(net, clock, 1000u64)
  out.println("the sum is ${sum.load()}")
  0u8
}
```

```text
the sum is 10100
```

**Use `takeAsync` in tasks.** A `take` that waits holds its thread, and the 129th that waits at the same time is refused with `Fail.Busy`. **Built with `--via-c`, a program that uses the blocking calls must not wait suspended anywhere,** with a pool or without one: no `takeAsync` or other suspended call, and no `clock.sleepMs` in a task. There a single task that has slept suspended and then blocks keeps the sleep of every other task from ending until it is done, however many threads there are (measured: a sleep of 6 ms took 311 ms, 60 times of 60). In a pool that other task may be the one that holds the connection, and everybody waits until his time is over. So choose one form for the whole program: `take`, `give`, `tend` and `shut`, or `takeAsync`, `give`, `tendAsync` and `shutAsync`. A suspended wait is looked at every 5 ms there, so a pool with a `wait` of 5 ms or less may never log in with `takeAsync`. The default build has no such limit.

### What the next user finds

`give` sends a reset behind the last statement and does not wait for it; the next `take` reads the answer. A reset that fails, or has no answer within a second of `give`, closes the connection, and that `take` goes on with another one and keeps its place in line. Without a statement since the `take` no reset is sent. So the next user finds no setting, role, temporary table, advisory lock, `LISTEN`, cursor or sequence value of the last one, none of his notices, failures or time limits, and no cancel handle of his reaches the connection any more.

- **The second for the reset is fixed.** Resetting took less than 0.1 ms after an ordinary user, 18 ms after a temporary table of 270 MB and 113 ms after a thousand temporary tables; beside 16 busy sessions 0.1, 105 and 1,404 ms. So only the last of these costs a new login on a server that is overloaded, and that login is all it costs: no call fails for it while there is time left in `wait`. (Measured in a container with 4 processors and `fsync` off; on a slow disk, dropping many files takes longer.)
- **The connection is closed, and not reset**, when a transaction or a result is open, when a cancel is under way or its outcome is not known, or when the connection is dead. An open transaction or result is also a failure that `give` returns. `begin()` alone, with no statement after it, has sent nothing: the connection stays.
- **The reset is `DISCARD ALL`, and no prepared statement outlives `give`**, not even one of `prepare()`: the server reads a text in the types, tables and settings of the session that parses it, and keeps what it read. The price with the statement cache on: a text is parsed at its first use in each `take`, and once more, under a name, when the same `take` uses it again; that adds no round trip.
- **What the reset does not undo:** a custom setting (`app.tenant`) that was never set before reads as an empty text and not as NULL; `setseed`; what an extension keeps for the session (`dblink` connections); a replication origin (`pg_replication_origin_session_setup`), which stays the session's; and a PL/pgSQL function that was called in the session, which keeps what it was compiled with: types by `%TYPE` found under another `search_path` or in a temporary table that hid another one, and `standard_conforming_strings`. If you change the `search_path` or hide a table and call such functions, close the connection before you give it back: `db.close(net)`, then `give`; the next user gets a new login.
- **A listener does not belong in a pool.** `LISTEN` ends with `give`, and notifications that come while a connection rests are dropped, as notices are. Use a connection of its own.
- **`reset(PgReset.Never)`** sends no reset, and the statements of the cache live on from user to user, those of `prepare()` too. Then everything crosses to the next user, without an error: settings, roles, temporary tables, what the functions of PL/pgSQL have planned (after an `ALTER TYPE` a field can be NULL by such a plan; a pool with `learnTypes()` ends that on each connection that learns again), and with the cache on also values that are read in the types and settings of the one who ran the text first (`'01/02/2026'` in his `DateStyle`, a parameter in the column type of his temporary table). Only for a program that changes nothing in its sessions. Open transactions are closed all the same.
- **Behind a pooler in transaction mode** the reset reaches whichever server connection carries it, perhaps not the one that was used: change settings only with `SET LOCAL`, and leave the statement cache off (the next section says why). `Never` then loses nothing and saves the reset.
- **A connection is given back once, by the copy that was used last.** A second `give`, a stale copy or a connection of another pool is refused with words of its own and changes nothing; a call on a copy after `give` is `Fail.Closed` (`next()` once the rows are used up that this copy had received). A user who does not give a connection back keeps it: the message of a `take` that ran out of time says how long the longest one has been out.

## The statement cache, and poolers

**When the server behind a pooler is exchanged for another one, a value of a type of your own is refused until `learnTypes()` is called again, and values can be read wrong**: what to do is said under [Connect, read rows](#connect-read-rows), and for a pool under [Taking and giving yourself](#taking-and-giving-yourself).

`pgOptions(..).statementCache(n)` turns the cache on with n entries (at most 4,096; 256 is a good number). **It is off by default**, and with it off the bytes on the wire are those of a client without one. A statement that is used a second time
is parsed under a name of the connection and then run without a Parse. The key is the SQL bytes and the types of the parameters. A statement over 16 KiB is never kept; at most 1 MiB of text for all entries together; the least recently used entry goes first.
`uncached()` keeps the next query out of the cache; `prepare(net, clock, sql, params)` makes an entry at once that is not evicted and `queryPrepared(..)` runs it; `closePrepared(ps)` removes it.

- **A hazard that no error shows.** A parameter of open type is fixed when the statement is parsed. If a column's type changes while a statement is cached (float4 to float8, timestamp to timestamptz), a later INSERT with a parameter whose type
  the SQL leaves open is read in the old type and the value is stored changed, with no error. The remedies: name the type in the SQL (`$2::float8`, `$1::timestamptz`); or, after such a DDL, a new connection or `DISCARD ALL` on each open one; behind a pooler `DISCARD ALL` reaches only the
  server connection that carried it, so renew the pooler's server connections (`RECONNECT` on PgBouncer's console). Giving the parameter its type in the client (`params().float8(..)`) is not a remedy.
- **A value that does not fit the remembered type is not refused by it.** The table can have changed since: a float where the entry says `text`, a list of floats where it says `text[]`. The client asks the server once, with nothing run by it (`typeQuestions()` counts it). When the value fits the type that the server names now, the entry is made anew and the call goes; when it does not, the call
  fails with `Fail.Untyped`, nothing has run, and the entry stays. So a value that never fits costs a round trip each time. This holds for floats, timestamps, intervals and the lists that are written for their place; in a batch or a pipeline for such lists only, for a single value there goes with a Parse of its own.
- **The same hazard when the session changes, also without an error.** The server reads a cached text once, at its second use, and keeps what it read: a **literal** in the `DateStyle`, `TimeZone` and `IntervalStyle` of that moment (`'01/02/2026'` stays a day in January when you go over to `DMY`), and the **type of a parameter** that the SQL leaves open, taken from the table that was found then. After `SET DateStyle`, a `SET LOCAL` in a transaction, another `search_path`, or a temporary table that hides another one or is dropped, the text goes on with the old reading, and the answer can be one that is right in neither setting. Names of tables, and the values of parameters, are read anew each time. What cures it: `uncached()` before the call, for this one call; `DISCARD ALL` and then your settings again (it ends everything the session has: settings, temporary tables, `LISTEN`); or the cache left off. Values as parameters with their type in the SQL (`$1::date`) do not have the hazard. A pool with `PgReset.Always` forgets all statements at `give`.
- **A table made again behind a pooler that keeps its statements by the text.** Another client can then meet the statement of the old table, with an error at Bind and nothing run. A call with a list that was asked for is repeated once with a new text (42804, outside a transaction, `cacheRepeats()` counts it). A single value fails, or a list in a transaction, once with 42804 and up to twice with another error such as 22P02; the calls after it go.
- **After an `ALTER TYPE .. DROP ATTRIBUTE` or `ADD ATTRIBUTE`** a session that stood before can go on with its old plans, by the server's own rule and in every client: a kept statement that takes a field, `(c).a`, that makes a row, `ROW($1, $2)::t`, also for the row of a table after an `ALTER TABLE`, and the statements inside a PL/pgSQL function, these
  with the cache off as well. A value that goes as text, `$1::text::t`, makes no difference. They know a field by its number, and when it was dropped and made again **the value is NULL, without an error**. What helps is `DISCARD PLANS` in each such session, or new connections (behind PgBouncer new server connections: `RECONNECT` and then `WAIT_CLOSE` on its console, run with 1.24.1 and 1.26.2). What this client does by itself: a statement with a `composite` in its values never gets a name at the server (its entry remembers the types of the places only), and `learnTypes()` sends `DISCARD PLANS` when a composite type has other fields than
  the call before had found, or was not known to the call before; a pool with `learnTypes()` does that on each connection that learns again. What it cannot see: a table, a composite that goes as text, and a field that a kept statement reads; for these only the `learnTypes()` of a changed type helps; a connection that has not called `learnTypes()` again; and behind a pooler every other server connection, since `DISCARD PLANS` reaches one, as a rule the one that answered (for the rest `RECONNECT` and `WAIT_CLOSE`, as above). That holds also for a function that is called there with a `composite`, whose checks look at the value and not at what the function makes of it.
- **When the server says the entry is wrong** (0A000 after DDL, 26000 after a `DEALLOCATE` or another pooler session) the call is repeated once if nothing has run and the call still has time: the error came at Bind, the query was alone in its flight, and no transaction is open. For a statement with a `composite` that is so for every error at its Parse or Bind, since only the types of its places were remembered. The entry is forgotten all the same, and so are all entries when a `DISCARD` or `DEALLOCATE` has failed. A 57014 at Bind (a cancel) says nothing of the entry, and nothing is sent again after the time limit has struck.
- **Behind PgBouncer in transaction mode leave the cache off**, unless all clients of the pooler work in the same settings. PgBouncer keeps a statement of the server by its text and gives it to every client: when one of them has used the text after `SET LOCAL DateStyle` or `SET LOCAL search_path`, another one gets an answer read in the first one's settings, without an error, and the reset of a pool does not prevent it. With the cache off the answers were right. While nobody changes a setting they are the same with the cache on and off (transaction mode with the default `max_prepared_statements`, and session mode). With `max_prepared_statements = 0` in transaction mode the cache does harm: leave it off there and behind any pooler that does not track prepared statements. PgBouncer announces `pgbouncer.pool_mode` and `pgbouncer.max_prepared_statements` since 1.26, and the client then turns the cache off by itself in that case (tested with 1.26.2); 1.24.1 announces nothing, and with a positive number the cache stays on, with the danger named above.
- **What was run for the two points on settings** (`tests/settings.sh`, PostgreSQL 17, PgBouncer 1.24.1 with one server connection and its default of 200 statements). On one connection nine cases, each with the cache off and on: `DateStyle` (also by `SET LOCAL`), `TimeZone` and `IntervalStyle` with a literal; `search_path` and a dropped temporary table with an open parameter; `search_path` with a table name; `DateStyle` and `TimeZone` with the value as a parameter. The first six went wrong with the cache on, the last three did not; with the cache off, after `uncached()` and after `DISCARD ALL` all were right. Behind PgBouncer two clients and two cases (`SET LOCAL DateStyle` with a literal, `SET LOCAL search_path` with an open parameter): with the cache on the second client's answer was wrong in both, with the cache off right in both.
- After a DDL that changes a cached statement's result type the statement is parsed again under a new text, so that a pooler that keeps its statements by the text cannot find the stale one (see [docs/DESIGN.md](docs/DESIGN.md)).

## Build and test

The dependencies are in `../deps/` as described above. Set `CLEVER_BIN` to the compiler or put `clever` on PATH; the tests also need PostgreSQL 17 (`initdb`, `postgres` and `psql` on PATH), PgBouncer for the suites behind a pooler (`PGBOUNCER` names the program, `pgbouncer` unless set; `copytx` needs 1.26.2 or later and says so with an older one),
`perl`, and for some suites a C compiler.

```sh
tests/run.sh
tests/run.sh --full
tests/run.sh --suite NAME
```

`--full` needs much memory: the compiler takes about 4 GB for the suspended form of `cache`, which runs beside three other lanes. The gate, which proves the dependencies' laws again, takes 3.7 GB (limit 4 GB, one Lean at a time by `tools/onelean.pl`, its temporary files on the disk) and runs alone at the end. This version did not run `--full` in one piece: its lanes ran one by one with 4 GB, `gate` too, and `a-cache` with 7 GB.

`tests/run.sh` runs lanes side by side and ends with the list of the suites that were red. It checks the sources (`clever check`, `clever fmt --check`), proves the laws of `src/laws.clvr` and checks them for vacuity, runs the programs of this README (`tests/programs.sh`), and runs the suites below. `--full` adds the `gate` and samples more (more cut points and seeds for `cancelkill` and `cancelmodel`). `tests/unit/clever.lock` pins the public surface and must be current.

| suite | what it does |
|---|---|
| `onelean` | `tools/onelean.pl` with a stand-in for Lean: two runs do not overlap, a killed one lets the next go on, arguments, outputs and exit code come through; broken in seven ways it is red |
| `parts`, `refused` | what needs no server; programs that the compiler must refuse |
| `live`, `tx`, `getters`, `many` | against a real PostgreSQL 17: logins, encodings, values, the state table of every call in every state, transactions, every getter against every type, 100,000 queries on a heap of 8 MiB |
| `faults`, `rows` | scripted servers that cut, drip, stall, go silent, flood; rows read in several calls; time limits |
| `model`, `seriesmodel`, `cancelmodel` | random calls against a model of the state and of the data; `cancelmodel` adds limits, handles of other tasks, blocks, notifications, copies and the cache, judged by a second connection |
| `kill`, `serieskill`, `serieskept`, `seriesclose`, `cancelkill` | `mayHaveRun` against the table: the connection cut after every byte, or the server session killed; `cancelkill` cuts the cancel connection and the first connection while the limit strikes |
| `cache`, `cachekill`, `pooler`, `settings` | the statement cache, with the cache on in the kill suites, and behind PgBouncer; what a cached text keeps when a setting changes |
| `closeonce` | a socket is closed once, whichever copy of the connection closes it, by default and with `--via-c` |
| `series*` | batches, pipelines and scripts: sizes up to 100,000, large pieces that wait while the connection ends, failures at every place, the cache in a series |
| `cancel`, `canceller`, `cancelser`, `cancelkey`, `cancelrace`, `cancelgap`, `sendgap` | the time limit with a cancel for a statement and for a series, the handle of another task and its race against the next call (exact by the number of the call), the key of the session, the clock that runs from the moment bytes leave (a delay planted between the send and the first look) |
| `notices`, `listen`, `notsleak` | notices; LISTEN/NOTIFY (quoting, the room of 1 MiB, the order of `notification()`, bytes, a result open); the queue of notifications does not grow for good |
| `smallkill`, `smallmodel`, `smallkept`, `smallk2`, `smallwk`, `serieswk`, `serieswall` | the cutting, killing and walking suites again with a window of 56 statements (`tests/seriessmall.sh`); random walks over the whole API, also with the wall of the loops raised |
| `scrub` | what a login leaves in memory (Linux, needs `/proc` and perl; refused where it cannot read them): after a login the memory of the process is read and holds none of the keys of the SCRAM exchange and no form of the password outside the caller's own buffer, in the default and the release build; with `--no-zeroize-secrets` it holds the keys, so that the scan is known to see |
| `susp`, `twins` | the suspended calls of one connection against PostgreSQL 17, built by default and with `--via-c` (a call ends when the server answers; a limit; a cancel from another task; a notification; 16 MiB sent; 16 tasks); and the check that the twins in `src/` are what `tools/twins.pl` derives, with eighteen controls where the tool must stop. The suites named under "Suspended calls, for tasks" run through the twins too: `ASYNC=1 tests/run.sh --suite NAME`, and `--async` runs them all |
| `book`, `bookplants1`, `bookplants2`, `pool`, `poolblocks`, `poolage`, `poolplants1` to `3`, `restlist` | the pool: its book without a server (laws, single cases, a simulation, a model in Perl, real threads), the pool against PostgreSQL 17 and a scripted server, blocking and suspended (what a user leaves behind, every way out of a block, another connection in the place of the block's own, random blocks, every answer to a reset and to a question, ages, a proxy that goes silent, a password that changes, `shut` at every moment, inserts through all of that compared with the rows, cancels, handles, memory), and the list of what becomes of every field of a connection; a plant for each rule |
| `lists`, `listplants` | what is inside a value: every type with a getter in lists of 1 to 600 elements and in records, 1 to 6 dimensions and other lower bounds, against the same values as rows of their own; types of the database; every shape that is refused, by its message; 29,724 changed and cut values, ranges and multiranges among them, each judged by the server too: nothing is taken that the server refuses, and nothing is read differently; and each rule of it broken once, after which a suite must be red |
| `listask`, `listgate`, `askplants` | lists as parameters whose type the client asks for: 6 sorts of elements into 34 types of place, random lists there and back against the server's own text of the values, the calls, the cache, an entry of the cache from before the table was changed (a call, a batch, a pipeline, prepared, in transactions, two clients), a pool and PgBouncer in transaction mode; what happens between the question and the statement: both time limits, an `ALTER` by another session, a cancel, the connection cut at every byte, answers that lie; and each rule broken once |
| `composites`, `compplants` | composite types read: 32 sorts of fields (values, lists, domains, ranges) against the same values in a record; 40 random types of up to five levels for each of three seeds, against the server's `to_jsonb()`; composites in composites, lists, domains and ranges, without fields and with 1,600; fields added, dropped, renamed and changed by another session while the statement is kept; a constant in a kept statement; every refusal by its words, and the way it names; directly and through PgBouncer; each rule broken once |
| `compsend`, `compgate`, `compsendplants` | composite types as parameters: fields of every sort, composites in composites, in lists, domains and ranges, against what the server says of the stored value; every refusal by its words, with nothing sent; types that another session changes, drops and makes again, directly and through PgBouncer; statements that take a field by its name, functions that keep such statements, `ROW(..)::t`, and what `learnTypes()` does about them; a column that becomes another type while the client remembers it; a procedure that commits; a pool; a type that is changed and changed back while a statement is planned, dropped behind that, or given a field more, at chosen places in each level of isolation and in a storm, and the same in the middle of `learnTypes()`; a type that the session's own transaction made, learned and alters in a statement; a server without `currtid2()`, a role without the right to it, and a right that goes while connections stand; the type altered between any two messages of a call, a batch and a pipeline, after which the right value is stored or nothing, and what the error says of it is true; the messages of each call against a list; each rule broken once |
| `copycomp`, `copycompplants` | composites in typed rows: a field of each of 45 sorts, in composites, lists, domains, ranges and composites of them, with random values against `INSERT` with `params()`; every refusal by its words, with nothing stored; 200 types and 201; a type that another session alters before the COPY, between two rows and behind the last one, in six shapes, into a table and into one with a trigger; a view whose type no table uses, altered in place and back; a pool that learns the type again, whoever refused it, the client's check or the server; a session that ends right behind the refusal; a role that may not call `currtid2()`; the messages on the wire; directly and through PgBouncer; each rule broken once |
| `ranges`, `rangeplants` | ranges and multiranges read, sent, inserted and in typed rows of COPY: 19 types (the six built-in ones, ranges over twelve more types, a domain), each with every pair of no bound, two values and the infinities, the four kinds of brackets and the empty range, against the server's `lower()`, `upper()`, `lower_inc()` and the others and against its text; every sort of bound for every type of place; every refusal by its words, with nothing run, and what it names; NULL; pools, batches, pipelines; a place that changes its type earlier in the batch, between the question and the statement, and behind a statement that the cache or PgBouncer kept; each rule broken once |
| `exchange`, `exchangeplants1`, `exchangeplants2` | another server behind PgBouncer, in which the same oids are other types: 14 kinds of types against 15, as a value and in a list, as a parameter, in a batch, in a pipeline and in typed rows of COPY, with kept and with new statements; what a check of the learned types counts for, passed and failed; a server that changes at every flight; a pool. A direct connection to each server is the judge |
| `copyrows` | typed rows: random rows of 33 columns against `INSERT` with `params()` and with literals, compared by the server; every function of the row against every type of column; the rules one by one |
| `copylists` | lists in typed rows: random lists of 31 types of elements, with NULL elements, 1 to 6 dimensions and other first indexes, against the same lists by COPY as text and by `INSERT`, in text and in binary form, directly and through PgBouncer; every function of the row in the block of a list against 29 types; each way to write a wrong block, and the row behind it; 200,000 elements; a type that changes while the COPY is open |
| `copyrules` | typed rows: a value that is refused at any place among random rows, and what the table holds then; rows, and copies of rows and of the connection, used twice, and random calls on three copies of a connection, for bytes too; the limits of a value, a row and the time |
| `copyask` | what `copyRows` asks the server first: 43 tables and views as six roles, with triggers, rules, policies, partitions, defaults and sequences, each against `copyFrom`; a table that is exchanged while the COPY waits for it; text types with an input function of their own |
| `loopend` | a loop over `next()` that ended before the end of the data is never followed by `ok()` true: `copyTo` and `query`, also from the statement cache and in a transaction, ended in 17 ways (another copy of the connection, a loss with and without a word of the server, `close()`, the time limit, an error of the server, `rollback()` and others) behind 0, 1 and 700 rows, and the loop entered again |
| `copycut`, `copycalls`, `copyfake`, `copyto`, `copyout`, `copymem`, `poolcopy`, `copytx`, `copyplants1` to `3` | COPY, in with bytes and typed rows and out: the connection cut after every byte and the session ended behind every message, compared with the rows; each failure against PostgreSQL; a scripted server that judges what the client sends; 400 MB in and 540 MB out on a heap of 4 MiB, and one row of 200 MB in; out: four formats against the file that the server writes, a cancel that comes late, is lost or cannot be sent, and a cancel and `statement_timeout` while the program stands still; a file or a program of the server, alone and in a transaction, by every call, with the loop that repeats; with a pool, directly and behind PgBouncer; twelve clients behind PgBouncer outside transactions; a plant for each rule |
| `bench`, `cachebench`, `speed` | client CPU against hand-written loops on clever-pgwire, the cost of a lookup with and without the cache; `speed` needs a quiet machine and is in no lane |

Only PostgreSQL 17 on Linux was tested (on a server before 14, which nobody has run, the check of a composite might not notice a field that was dropped and added again with the same type), and PgBouncer 1.24.1 and 1.26.2: the suites `pooler`, `settings`, `pool`, `poolcopy`, `copycut`, `copylists`, `listask`, `ranges`, `exchange`, `composites`, `compsend`, `compgate`, `copycomp`, `cancel`, `cancelrace` and `serieswk` with both, `copytx` with 1.26.2. This version ran on ARM64 with every suite of `tests/run.sh`, with the suites that have a suspended form in that form too, and with the gate, but without the rest of `--full`. The last version that ran with all of `--full`, and on x86-64 with a part of the suites, had no pool and no COPY yet. Nothing of these two has run on x86-64. Two suites run only by name: `speed` and `seriesidlew`. Which parts of the behaviour are proven, tested or only assumed, and the defects that were planted to see each suite red, are in [docs/DESIGN.md](docs/DESIGN.md).

## Speed

Against a small C program on libpq 17 (`tests/speed.sh`, one machine, the loopback interface, PostgreSQL 17): at depth 1,000 in batches this client sends 150,425 statements per second against 149,500 for libpq and uses 0.49 us of CPU for each against 0.28; with the statement cache on, 496,252 against 531,500 and 0.46 us against 0.22. At depth 1 it sends at 0.97 to 0.98 of libpq's rate with 1.1 times the CPU. This client has a time limit on every wait, a bound on memory and `mayHaveRun`, which the C program has none of. The table and the method are in [docs/DESIGN.md](docs/DESIGN.md).

## License

[Apache License 2.0 with LLVM Exceptions](LICENSE) (`Apache-2.0 WITH LLVM-exception`). See also [NOTICE](NOTICE).
