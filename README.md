# clever-pgclient

A PostgreSQL client for CleverLang 0.4 (package `pgclient`) on [clever-pgwire](https://github.com/puneet2019/clever-pgwire)
(the protocol) and [clever-sasl](https://github.com/puneet2019/clever-sasl) (SCRAM-SHA-256, with
[clever-kdf](https://github.com/puneet2019/clever-kdf) under it). It opens the socket, keeps the time and decides
the policy: one flight for each query, rows read where they were received, a failure that stays until the program
has looked at it, a time limit on every wait for the server (the look-up of a host name is the system's and has none: see "Failures").

**What it cannot do yet**

- **No encryption.** `pgConnect` refuses without `plaintext()`, and `db.encrypted()` is always false. SCRAM does not send the
  password, but whoever can read the traffic can try guesses against it offline, and sees every query and every row. Use it on
  a loopback interface or a network you trust. There is no `prefer` mode and no fallback; passwords in clear and MD5 are not offered at all.
- **No cancel.** A call that reaches its time limit closes the connection (`Fail.Timeout`); the statement goes on in the server until it notices.
- **No LISTEN.** Notices and notifications are read and dropped.
- **No COPY.** A COPY statement ends the connection with `Fail.Protocol`.
- **A small set of types.** Whole numbers, floats, booleans, text and bytea go in and out; `uuid`, `date`, `timestamp`, `timestamptz` and
  `numeric` are read as the server's text. No arrays, ranges, composites or enums as values (write `::text`).

Version 0.1.0 is new code. Its tests and proofs are described below; nobody outside the project has audited it yet.

Speed against libpq on one machine: see "Speed" below.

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

Then a program of your own lists this package in its `clever.toml`; here, a directory `p1/` in the checkout `clever-pgclient`, with the first program below as `p1/main.clvr` (the package name in both files must be the same). In `p1/`, `clever lock --accept` records the surface of the program and its dependencies (read it first with `clever lock`), and `clever build --cgu 1 -o out` makes `out/p1`:

```toml
[package]
name = "p1"

[deps]
pgclient = { path = ".." }

[[bin]]
name = "p1"
entry = "main.clvr"
```

Programs that handle a password build with `clever build --cgu 1` on CleverLang 0.4.2. The programs below are compiled and run
by `tests/programs.sh` against PostgreSQL 17, and what they print is what is written under them. They need a server with the role `app`
(password in `PGPASSWORD`) and the database `shop`.

## Connect, read rows

`pgWith` connects, runs the block and closes. The options say how: `plaintext()` (required, see above), `scram()` or `trust()`, `database(..)`,
`port(..)`, `timeout(ms)` for each query (30 s unless told otherwise; the program's own time does not count), `connectTimeout(ms)` (10 s),
`maxMessage(..)`, `set(name, value)` for a setting sent with the first message, and `statementCache(n)`. `client_encoding` is always UTF8. The host is an address or a name (see "Failures" for the name). The time limit of a connection can be changed with `db.setTimeout(ms)`, and for the next call that starts something only with `db.timeoutOnce(ms)`; the constant `NO_LIMIT` means none, and 0 is refused.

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
name, json, jsonb and xml, and also `uuid`, `date`, `timestamp`, `timestamptz` (written in UTC, as `+00`) and `numeric` from their binary forms; any other type
is refused and the message proposes `::text`. In parameters, whole numbers go in binary with their type; text and floats go as text with the type left open (a float
as the shortest digits that read back to the same bits). A float whose type the server leaves open (`$1 < $2` with two floats, a float for a `bytea`, `name` or `text`
column, a domain) fails with `Fail.Untyped` and names the cast: write `$1::float8` in the SQL.

## Failures

- `ok()` is true when nothing has failed and changes nothing. `err()` returns the failure (a value of its own: `kind`, `sqlstate`, `message`, `detail`, `hint`,
  `constraint`, `position`, `step`, `query`, `mayHaveRun`) and is the one call that counts as looking at it. `describe()` is for logs: it leaves out the message of class 22,
  because the server quotes the parameter there; `err().message` has it.
- **A failure stays until `err()`** has been called. Until then no call that starts something sends anything, so a mistake cannot reach the next statement; `pgWith` and `close()` report it.
- **A getter that does not fit fails the connection** (NULL where none was expected, another type, a column that is not there, a row that is over). It gives 0, `false` or `""`, and that
  value cannot reach the database, because no later call is sent until `err()` has been called for each. It can reach a file or a screen; `row.ok()` prevents that.
- **`mayHaveRun`** is false only when it is certain that the statement had no effect. It is true for a lost connection with the statement sent, and for a statement that the client does not know
  to be harmless (a `CALL` that commits and then fails). It speaks of what a rollback would have undone, rows and DDL; it does not speak of `nextval`, a session-level `SET`, `LISTEN`,
  `PREPARE`, advisory locks and the like. `isRetryable()` is true for a deadlock (40P01) and a serialization failure (40001) that certainly had no effect, and for nothing else.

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

- **A time limit closes the connection** (`Fail.Timeout`). The limit counts the time the client spends on the query while it waits for the server, for the whole query: a healthy result that is
  slower than the limit is cut, and a program that works for a minute between two rows is not. The statement goes on in the server until it notices, so set `.set(b"statement_timeout", b"5000")` as well.
  Connecting and the login have a limit of their own, counted by the clock. The socket never blocks. **The look-up of a host name is the system's (`getaddrinfo`) and has no limit**: when that matters, give the host as an address (`b"127.0.0.1"`); a name is accepted too.
- **The server must prove it knows the password**: SCRAM's signature is verified before the login counts, and the iteration count the server asks for is judged before the calculation, which nothing can
  interrupt: fewer than 4,096, more than 1,000,000 or more than 250 for each millisecond left are refused with `Fail.Connect`.
- **The password lives in one function**, `login` in `src/login.clvr`, as a `Secret`; the library's copies and the SCRAM keys are wiped on every way out. The caller's own copy of the password (the `Bytes` it passes,
  an environment variable) is the caller's to wipe: the library only borrows it.
- **A copy of the connection** (`share()`) is noticed: the one used second is refused and gives up. The count of getter misfits is shared, too.
- **Memory.** A parameter or a row is copied a few times, so a program that sends or reads large values needs a heap larger than the default: it says `@limits(heap = ..)` on `main`, and `maxMessage(..)` for the longest message it accepts from the server (16 MiB by default;
  a longer one ends the call with `TooLarge`).
- **A result left open** (`query()` and no `next()` to its end) is a failure when the connection is closed: its outcome was not read.

## Transactions

`begin()` sends nothing: `status()` says `Open` at once, and BEGIN travels in the flight of the next statement, under one Sync. `commit()` is true only when the server answered `COMMIT` and the connection is outside a
transaction afterwards. A COMMIT of a failed transaction is `Fail.Aborted` (the tag ROLLBACK; nothing was kept). **A COMMIT that was cut, timed out or lost its connection after a byte of it left has
`mayHaveRun` true and `isRetryable()` false: it may have been taken.** A program that gets it must not run the transaction again; it looks for the effect (a new connection, a query for what the transaction was to write: a key,
a marker row written in the same transaction) and decides from that.

`transaction` begins, runs the block, and commits only when the block returned `true` and nothing is wrong: no failure or misfit nobody looked at, no result left open, and a block that did not end the transaction itself.
Otherwise it rolls back and returns `false`; `err()` says why (or is `None` when the block itself said `false`: here, an account that does not exist). It always leaves the connection outside a transaction, or closed.
`transaction()` inside `transaction()`, and `begin()` inside it, are `State`. The block is a plain function: a `while` loop in it is refused by the compiler, `each` is fine.

<!-- program: 4 -->
```clever
package p4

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

<!-- program: 5 -->
```clever
package p5

import pgclient.*

fun main(io: Io): U8 {
  val (out, _, _, _, clock, rng, net, args) = io
  val options = pgOptions(b"127.0.0.1", b"app").database(b"shop").plaintext().scram()
  val password = args.env(b"PGPASSWORD") ?: b""
  val e = pgWith(net, rng, clock, options, password) { db, n, c ->
    val done = db.transaction(n, c) { tx, n2, c2 ->
      var ids = Buf<I64>()
      tx.each(n2, c2, b"SELECT id FROM jobs WHERE state = 'new' FOR UPDATE", params()) { row ->
        val id = row.int8(0u64)
        if (id % 2i64 == 0i64) { ids.push(id) }
      }
      for (id in ids) {
        tx.exec(n2, c2, b"UPDATE jobs SET state = 'done' WHERE id = $1", params().int8(id))
      }
      true                                // a failure above keeps this from being committed
    }
    if (done) { out.println("done") }
  }
  if (e.failed()) {
    out.println(e.describe())
    return 1u8
  }
  0u8
}
```

```text
done
```

If the block ends the transaction itself (`commit()`, `rollback()`, `COMMIT`, `END`, `ROLLBACK`, `ABORT`, also with AND CHAIN) `transaction()` always fails, whatever the block returns, and its `mayHaveRun` is true unless it is known
that nothing of the block was kept. `ROLLBACK TO SAVEPOINT` is not an end. `rollback()` leads out of every state, whatever is unseen, drops an open result, and is true when the connection is outside a transaction and alive.
`close()` in a transaction is `State` (the server rolls it back), and so is `pgWith` that returns inside one. If a copy of the connection is used in the block, `transaction()` is `false` (`Closed`, `mayHaveRun` true) and closes the socket.

## Batches, pipelines and scripts

Three kinds; take the one that fits the work. A **batch** is one Sync: outside a transaction it is one implicit transaction, the first failure of the server skips the rest and undoes it (work that belongs together).
A **pipeline** has a Sync for each statement: each fails alone and the others go on (independent statements). A **script** is the simple protocol: one text, several statements, no parameters, rows as text (DDL, migrations).
Make the list with `queries()` and `q.add(sql, params)`, send it with `db.batch(n, c, q)`, `db.pipeline(n, c, q)` or `db.script(n, c, sql)`, and read it with one loop: `nextResult()`, `next()`, `endResult()`, and `err()`
when `endResult()` is false (`err().query` is the statement, from 0), then `finish()` at the end. A `finish()` that is true says that every statement of a batch or script worked and the end was read; for a pipeline it says that all was read:
a statement that failed was told at its own `endResult()` and is not told again, so check each `endResult()`.

<!-- program: 6 -->
```clever
package p6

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

Until the series is read no other call that starts something runs (`Busy`); `rollback()`, `close()` and the end of `transaction()` end it: nothing more is sent, what came is read, and the connection is left clean or closed.
**`rollback()` undoes nothing that a batch, pipeline or script outside a transaction has done**: it ends the series, and `true` only means "outside a transaction and alive". Use `transaction()` or `begin()` when the statements must be undone together.
**After an early `rollback()`, `close()` or a loss, up to 1,016 statements of a pipeline outside a transaction may have run beyond those whose results you read** (the window of statements that are out at one time; each of them commits by itself). A failure from `close()` or from a loss says so: its `mayHaveRun` is true when anything may have been kept, and `isRetryable()` is false. A `rollback()` that returns true has no failure and says nothing about them.
`begin()` in front of a pipeline or a script costs one round trip more (its BEGIN goes out alone and is answered; if it fails nothing of the series is sent and the block stays failed until `rollback()`); in front of a batch it costs none.
A batch answers `PREPARE TRANSACTION` outside a block with the tag ROLLBACK and commits what came before it. One time limit holds for the whole series. `mayHaveRun` is false only with positive evidence that nothing was kept; once a series is over,
a failure of it speaks for the whole series, so `isRetryable()` is false when anything was kept. The rule for each statement, the server's tag table and the state table are in [docs/DESIGN.md](docs/DESIGN.md).

## The statement cache, and poolers

`pgOptions(..).statementCache(n)` turns the cache on with n entries (at most 4,096; 256 is a good number). **It is off by default**, and with it off the bytes on the wire are those of a client without one. A statement that is used a second time
is parsed under a name of the connection and then run without a Parse. The key is the SQL bytes and the types of the parameters. A statement over 16 KiB is never kept; at most 1 MiB of text for all entries together; the least recently used entry goes first.
`uncached()` keeps the next query out of the cache; `prepare(net, clock, sql, params)` makes an entry at once that is not evicted and `queryPrepared(..)` runs it; `closePrepared(ps)` removes it.

- **A hazard that no error shows.** A parameter of open type is fixed when the statement is parsed. If a column's type changes while a statement is cached (float4 to float8, timestamp to timestamptz), a later INSERT with a parameter whose type
  the SQL leaves open is read in the old type and the value is stored changed, with no error; an open parameter compared with such a column is read in the old type too. This is how prepared statements work, directly and through PgBouncer alike
  (`tests/cache` and the pooler suite show it). The remedies: name the type in the SQL (`$2::float8`, `$1::timestamptz`); or, after such a DDL, a new connection or `DISCARD ALL` on each open one; behind a pooler `DISCARD ALL` reaches only the
  server connection that carried it, so renew the pooler's server connections (`RECONNECT` on PgBouncer's console). Giving the parameter its type in the client (`params().float8(..)`) is not a remedy.
- **When the server says the entry is wrong** (0A000 after DDL, 26000 after a `DEALLOCATE` or another pooler session) the call is repeated once if nothing has run: the error came at Bind, the query was alone in its flight, and no transaction is open.
  Inside a transaction the error aborts it and is reported; the entry is forgotten all the same.
- **Behind PgBouncer** (`tests/pooler.sh`, PgBouncer 1.24.1 in front of PostgreSQL 17, transaction mode, the default `max_prepared_statements`, and session mode): the answers are the same with the cache on and off, no INSERT is doubled or lost,
  and `transaction()` and `mayHaveRun` hold with the server sessions killed, the client side cut, and the pooler killed and started again. With `max_prepared_statements = 0` in transaction mode the cache does harm (the entry lives in one
  server session and the next flight may go to another); leave the cache off behind such a pooler and behind any pooler that does not track prepared statements. A pooler of version 1.26 announces `pgbouncer.pool_mode` and
  `pgbouncer.max_prepared_statements`, and the client then turns the cache off by itself where it must (tested on a scripted server).
- After a DDL that changes a cached statement's result type, the statement is parsed again under a new text (a line comment after the SQL) so that PgBouncer, which keeps its statements by the text, cannot find the stale one; a statement used only inside
  transactions fails once after the DDL and then works. The details are in [docs/DESIGN.md](docs/DESIGN.md).

## Build and test

The dependencies are in `../deps/` as described above. Set `CLEVER_BIN` to the compiler or put `clever` on PATH; the tests also need PostgreSQL 17 (`initdb`, `postgres` and `psql` on PATH), PgBouncer 1.24.1 for the pooler suite,
`perl`, and for some suites a C compiler.

```sh
tests/run.sh
tests/run.sh --full
tests/run.sh --suite NAME
```

`tests/run.sh` runs lanes side by side, each with its log and its exit code. It checks the sources (`clever check`, `clever fmt --check`), proves the laws of `src/laws.clvr` (or tests the ones `tests/tested_laws.txt` lists) and checks them for vacuity,
compares the `declassify` sites, runs the programs of this README (`tests/programs.sh`), and runs the suites below. `--full` adds the `gate` (it proves the dependencies' laws again) and samples more. `tests/unit/clever.lock` pins the public surface
and must be current.

| suite | what it does |
|---|---|
| `parts`, `refused` | what needs no server; programs that the compiler must refuse |
| `live`, `tx`, `getters`, `many` | against a real PostgreSQL 17: logins, encodings, values, the state table of every call in every state (the programs `table` and `second` that `live` builds and runs), transactions, every getter against every type, 100,000 queries on a heap of 8 MiB |
| `faults`, `rows` | scripted servers that cut, drip, stall, go silent, flood (`faults` runs the program `fake`); rows read in several calls; time limits |
| `model`, `seriesmodel` | random calls against a model of the state and of the data |
| `kill` (with `txkill`), `serieskill`, `serieskept`, `seriesclose` | `mayHaveRun` against the table: the connection cut after every byte, or the server session killed, for statements, transactions and series |
| `cache`, `cachekill`, `pooler` | the statement cache, with the cache on in the kill suites, and behind PgBouncer |
| `series*` | batches, pipelines and scripts: sizes up to 100,000, large pieces that wait while the connection ends, failures at every place, the cache in a series, the claim of a series by the calls after it |
| `seriespieces`, `seriesfail` | how many pieces and round trips a batch or a pipeline of 128 and 1,000 statements takes through a proxy with a delay; the client CPU of 20,000 failed statements against 20,000 that worked, as a ratio |
| `smallkill`, `smallmodel`, `smallkept`, `smallk2`, `smallwk` | the cutting, killing and walking suites again in a copy of the package whose window is 56 statements (`tests/seriessmall.sh`): the window of the build is 1,016, and a series of 60 to 166 statements crosses it only there |
| `serieswk`, `serieswall` | random walks over the whole API, and the same walks with the wall of the loops raised so that a loop that spins without progress takes seconds |
| `bench`, `cachebench`, `speed` | client CPU against hand-written loops on clever-pgwire, the cost of a lookup with and without the cache; `speed` needs a quiet machine and is in no lane |

Only PostgreSQL 17 (and PgBouncer 1.24.1 for `pooler`) on Linux was tested, on ARM64 and on x86-64. Two suites run only by name: `speed` and `seriesidlew` (`seriesidle` in a build in which every wait returns at once, for a planted defect). Which parts of the behaviour are proven, tested or only assumed is in [docs/DESIGN.md](docs/DESIGN.md).

## Speed

`tests/run.sh --suite speed` (in no lane) runs the same work with this client and with a small C program on libpq (`tests/speed/libpq.c`, libpq 17 in pipeline mode, binary parameters and results, every value decoded and checked), and with `pgbench`. The statement is
`SELECT v FROM kv WHERE k = $1` with random keys over a table of 100,000 rows. A batch has one Sync for the whole depth, a pipeline one for each statement. With the cache off this client sends the unnamed statement and libpq uses `PQsendQueryParams`; with
the cache on (256 entries) both use a named statement. The figures are the medians of 7 paired rounds of 2 s, and each ratio is the median of the ratios of the rounds, the order of the three programs changing from round to round; CPU is the user and system time of the client process with the CPU of a run that does no work
taken off; the server's CPU is not counted.

The machine: ARM64, a Linux container, PostgreSQL 17 on the same machine over the loopback interface, nothing else running. The run is `tests/speed.sh` at the state of this version.

| depth | calls | cache | statements/s ours | statements/s libpq | ratio | CPU us per statement ours | CPU us per statement libpq | ratio |
|---|---|---|---|---|---|---|---|---|
| 1 | batch | off | 29,023 | 29,755 | 0.98 | 8.46 | 7.71 | 1.1 |
| 1 | batch | on | 35,653 | 36,990 | 0.97 | 8.48 | 7.58 | 1.1 |
| 1 | pipeline | off | 28,992 | 29,606 | 0.98 | 8.48 | 7.63 | 1.1 |
| 1 | pipeline | on | 36,064 | 37,176 | 0.97 | 8.47 | 7.51 | 1.1 |
| 16 | batch | off | 111,208 | 115,512 | 0.96 | 1.14 | 0.85 | 1.3 |
| 16 | batch | on | 258,744 | 279,624 | 0.93 | 0.91 | 0.63 | 1.4 |
| 16 | pipeline | off | 77,112 | 80,000 | 0.97 | 4.10 | 3.50 | 1.1 |
| 16 | pipeline | on | 159,032 | 160,448 | 0.99 | 2.61 | 2.25 | 1.1 |
| 128 | batch | off | 142,144 | 143,424 | 0.99 | 0.56 | 0.36 | 1.5 |
| 128 | batch | on | 404,992 | 455,424 | 0.89 | 0.50 | 0.26 | 2.0 |
| 128 | pipeline | off | 79,296 | 77,593 | 1.02 | 4.00 | 3.72 | 1.1 |
| 128 | pipeline | on | 180,928 | 181,120 | 0.99 | 2.41 | 2.04 | 1.2 |
| 1000 | batch | off | 150,425 | 149,500 | 0.99 | 0.49 | 0.28 | 1.7 |
| 1000 | batch | on | 496,252 | 531,500 | 0.93 | 0.46 | 0.22 | 2.1 |
| 1000 | pipeline | off | 78,882 | 79,183 | 1.00 | 4.21 | 3.75 | 1.1 |
| 1000 | pipeline | on | 179,231 | 177,500 | 1.01 | 2.49 | 2.15 | 1.2 |

- At depth 128 and 1,000 in batches this client sends statements at 0.89 to 0.99 of the rate of libpq, and uses 1.5 to 2.1 times its CPU for each statement; the largest ratio is in the batches with the cache on, 2.1 times at depth 1,000. In pipelines and at depth 1 it uses 1.1 to 1.2 times the CPU and sends at 0.97 to 1.02 of its rate; in batches of 16, 1.3 to 1.4 times the CPU at 0.93 to 0.96.
- This client has a time limit on every wait for the server, a bound on memory and `mayHaveRun`, which the C program has none of; the figures say what the checks cost on this machine, not what they are worth.
- One machine without a network says little about yours. With a network between client and server the number of round trips decides at depth 128 and more: `tests/seriespieces.sh` counts them (a batch or a pipeline of 1,000 statements takes 2 turns through a proxy with 5 ms of delay in each direction).

## License

[Apache License 2.0 with LLVM Exceptions](LICENSE) (`Apache-2.0 WITH LLVM-exception`). See also [NOTICE](NOTICE).
