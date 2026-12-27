# clever-pgclient

A PostgreSQL client for CleverLang 0.4 (package `pgclient`) on [clever-pgwire](https://github.com/puneet2019/clever-pgwire)
(the protocol) and [clever-sasl](https://github.com/puneet2019/clever-sasl) (SCRAM-SHA-256, with
[clever-kdf](https://github.com/puneet2019/clever-kdf) under it). It opens the socket, keeps the time and decides
the policy: one flight for each query, rows read where they were received, a failure that stays until the program
has looked at it, a time limit on every wait for the server (the look-up of a host name is the system's and has none), a statement
that the limit strikes is cancelled and the connection stays, a handle that another task cancels with, notices, and LISTEN/NOTIFY.

**What it cannot do yet**

- **No encryption.** `pgConnect` refuses without `plaintext()`, and `db.encrypted()` is always false. SCRAM does not send the
  password, but whoever can read the traffic can try guesses against it offline, and sees every query and every row. Use it on
  a loopback interface or a network you trust. There is no `prefer` mode and no fallback; passwords in clear and MD5 are not offered at all.
- **No COPY.** A COPY statement ends the connection with `Fail.Protocol`.
- **A small set of types.** Whole numbers, floats, booleans, text and bytea go in and out; `uuid`, `date`, `timestamp`, `timestamptz` and
  `numeric` are read as the server's text. No arrays, ranges, composites or enums as values (write `::text`).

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
name, json, jsonb and xml, and also `uuid`, `date`, `timestamp`, `timestamptz` (written in UTC, as `+00`) and `numeric` from their binary forms; any other type
is refused and the message proposes `::text`. In parameters, whole numbers go in binary with their type; text and floats go as text with the type left open (a float
as the shortest digits that read back to the same bits). The type that the server describes for a float must be `float4`, `float8` or `numeric`: a float for a place that the server
leaves open (`$1 < $2` with two floats), for a `bytea`, `name` or `text` column, a domain, and for an integer place (`int2`, `int4`, `int8`: `count(*) / $1` with 2.0 would be a division of
whole numbers, 3 for 7 rows, since the digits `2` are an integer there) fails with `Fail.Untyped` and names the cast: write `$1::float8` in the SQL. An INSERT of `float8(3.0)` into an integer column
is refused for the same reason (as one of 3.5 always was): give a whole number parameter, or write `$1::float8`, and then the server rounds in silence (2.5 is stored as 2). The NULL of a float goes open as its value goes and is not checked, except that it
is `Fail.Untyped` for a place that is an array (`af = af || $1` would take it for a NULL list and append nothing; write `$1::float8`, which appends a NULL element). What a float NULL does,
its value always did: `$1 IS NULL OR x > $1`, `concat($1)`, `to_json($1)` and the like need the cast `$1::float8`, and `coalesce($1, 1) / 2` is a division of whole numbers.
A float beside a `real` column is compared as `real` (its type is left open and takes the column's): write `$1::float8` to compare as double precision. A number given with `text()` takes the type of its place in the same way: use `int8()` or `numeric()` for a number.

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
- **Memory.** A program that sends or reads large values needs a heap larger than the default: it says `@limits(heap = ..)` on `main`, and `maxMessage(..)` for the longest message it accepts (16 MiB by default; a longer one ends the call with `TooLarge`). A result left open (`query()` and no `next()` to its end) is a failure when the connection is closed.
- **A copy of the connection** (`share()`) is noticed: the one used second is refused (`Closed`) and gives up, and it gives out nothing that it had kept.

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

`timeout(ms)` is the time one call may spend waiting for the server (30 s unless told otherwise; the program's own time between two rows does not count). When it is reached the library does not just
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

If the block ends the transaction itself (`commit()`, `rollback()`, `COMMIT`, `END`, `ROLLBACK`, `ABORT`, also with AND CHAIN) `transaction()` always fails, whatever the block returns, and its `mayHaveRun` is true unless it is known
that nothing of the block was kept. `ROLLBACK TO SAVEPOINT` is not an end. `rollback()` leads out of every state, whatever is unseen, drops an open result, and is true when the connection is outside a transaction and alive.
`close()` in a transaction is `State` (the server rolls it back), and so is `pgWith` that returns inside one. If a copy of the connection is used in the block, `transaction()` is `false` (`Closed`, `mayHaveRun` true) and closes the socket.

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

## The statement cache, and poolers

`pgOptions(..).statementCache(n)` turns the cache on with n entries (at most 4,096; 256 is a good number). **It is off by default**, and with it off the bytes on the wire are those of a client without one. A statement that is used a second time
is parsed under a name of the connection and then run without a Parse. The key is the SQL bytes and the types of the parameters. A statement over 16 KiB is never kept; at most 1 MiB of text for all entries together; the least recently used entry goes first.
`uncached()` keeps the next query out of the cache; `prepare(net, clock, sql, params)` makes an entry at once that is not evicted and `queryPrepared(..)` runs it; `closePrepared(ps)` removes it.

- **A hazard that no error shows.** A parameter of open type is fixed when the statement is parsed. If a column's type changes while a statement is cached (float4 to float8, timestamp to timestamptz), a later INSERT with a parameter whose type
  the SQL leaves open is read in the old type and the value is stored changed, with no error. The remedies: name the type in the SQL (`$2::float8`, `$1::timestamptz`); or, after such a DDL, a new connection or `DISCARD ALL` on each open one; behind a pooler `DISCARD ALL` reaches only the
  server connection that carried it, so renew the pooler's server connections (`RECONNECT` on PgBouncer's console). Giving the parameter its type in the client (`params().float8(..)`) is not a remedy.
- **When the server says the entry is wrong** (0A000 after DDL, 26000 after a `DEALLOCATE` or another pooler session) the call is repeated once if nothing has run and the call still has time: the error came at Bind, the query was alone in its flight, and no transaction is open. The entry is forgotten all the same, and so are all entries when a `DISCARD` or `DEALLOCATE` has failed. A 57014 at Bind (a cancel) says nothing of the entry, and nothing is sent again after the time limit has struck.
- **Behind PgBouncer** (transaction mode with the default `max_prepared_statements`, and session mode) the answers are the same with the cache on and off. With `max_prepared_statements = 0` in transaction mode the cache does harm: leave it off there and behind any pooler that does not track prepared statements. A pooler of version 1.26 announces `pgbouncer.pool_mode` and `pgbouncer.max_prepared_statements`, and the client then turns the cache off by itself where it must.
- After a DDL that changes a cached statement's result type the statement is parsed again under a new text, so that a pooler that keeps its statements by the text cannot find the stale one (see [docs/DESIGN.md](docs/DESIGN.md)).

## Build and test

The dependencies are in `../deps/` as described above. Set `CLEVER_BIN` to the compiler or put `clever` on PATH; the tests also need PostgreSQL 17 (`initdb`, `postgres` and `psql` on PATH), PgBouncer 1.24.1 for the pooler suite,
`perl`, and for some suites a C compiler.

```sh
tests/run.sh
tests/run.sh --full
tests/run.sh --suite NAME
```

`tests/run.sh` runs lanes side by side and ends with the list of the suites that were red. It checks the sources (`clever check`, `clever fmt --check`), proves the laws of `src/laws.clvr` and checks them for vacuity, runs the programs of this README (`tests/programs.sh`), and runs the suites below. `--full` adds the `gate` and samples more (more cut points and seeds for `cancelkill` and `cancelmodel`). `tests/unit/clever.lock` pins the public surface and must be current.

| suite | what it does |
|---|---|
| `parts`, `refused` | what needs no server; programs that the compiler must refuse |
| `live`, `tx`, `getters`, `many` | against a real PostgreSQL 17: logins, encodings, values, the state table of every call in every state, transactions, every getter against every type, 100,000 queries on a heap of 8 MiB |
| `faults`, `rows` | scripted servers that cut, drip, stall, go silent, flood; rows read in several calls; time limits |
| `model`, `seriesmodel`, `cancelmodel` | random calls against a model of the state and of the data; `cancelmodel` adds limits, handles of other tasks, blocks, notifications, copies and the cache, judged by a second connection |
| `kill`, `serieskill`, `serieskept`, `seriesclose`, `cancelkill` | `mayHaveRun` against the table: the connection cut after every byte, or the server session killed; `cancelkill` cuts the cancel connection and the first connection while the limit strikes |
| `cache`, `cachekill`, `pooler` | the statement cache, with the cache on in the kill suites, and behind PgBouncer |
| `series*` | batches, pipelines and scripts: sizes up to 100,000, large pieces that wait while the connection ends, failures at every place, the cache in a series |
| `cancel`, `canceller`, `cancelser`, `cancelkey`, `cancelrace`, `cancelgap` | the time limit with a cancel for a statement and for a series, the handle of another task and its race against the next call (exact by the number of the call), the key of the session |
| `notices`, `listen`, `notsleak` | notices; LISTEN/NOTIFY (quoting, the room of 1 MiB, the order of `notification()`, bytes, a result open); the queue of notifications does not grow for good |
| `smallkill`, `smallmodel`, `smallkept`, `smallk2`, `smallwk`, `serieswk`, `serieswall` | the cutting, killing and walking suites again with a window of 56 statements (`tests/seriessmall.sh`); random walks over the whole API, also with the wall of the loops raised |
| `bench`, `cachebench`, `speed` | client CPU against hand-written loops on clever-pgwire, the cost of a lookup with and without the cache; `speed` needs a quiet machine and is in no lane |

Only PostgreSQL 17 (and PgBouncer 1.24.1 for `pooler`) on Linux was tested, on ARM64 and on x86-64. Two suites run only by name: `speed` and `seriesidlew`. Which parts of the behaviour are proven, tested or only assumed, and the defects that were planted to see each suite red, are in [docs/DESIGN.md](docs/DESIGN.md).

## Speed

Against a small C program on libpq 17 (`tests/speed.sh`, one machine, the loopback interface, PostgreSQL 17): at depth 1,000 in batches this client sends 150,425 statements per second against 149,500 for libpq and uses 0.49 us of CPU for each against 0.28; with the statement cache on, 496,252 against 531,500 and 0.46 us against 0.22. At depth 1 it sends at 0.97 to 0.98 of libpq's rate with 1.1 times the CPU. This client has a time limit on every wait, a bound on memory and `mayHaveRun`, which the C program has none of. The table and the method are in [docs/DESIGN.md](docs/DESIGN.md).

## License

[Apache License 2.0 with LLVM Exceptions](LICENSE) (`Apache-2.0 WITH LLVM-exception`). See also [NOTICE](NOTICE).
