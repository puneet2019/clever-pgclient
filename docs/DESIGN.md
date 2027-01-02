# Design

This file says how the library is built, what is proven, tested and assumed, and the rules that the
source and the tests follow. The README says how to use it; the function and field names here are those
of `src/`. A line about a piece of state names the message that sets it, the one that clears it and what
is assumed while no message shows it.

## Shape

A PostgreSQL client in pure CleverLang 0.4: it opens the socket, keeps the time and decides the
policy. The protocol is clever-pgwire's (`pgwire`, a sans-I/O engine that gives offsets into the
receive buffer and matches every reply to its request); SCRAM-SHA-256 is clever-sasl's (`sasl`, with
HMAC and PBKDF2 from clever-kdf). The library has no C ABI, no `export` and no `@noabort`: its API is
CleverLang functions and methods.

| File | What |
|---|---|
| `src/api.clvr` | `Pg` (one private field, a `Core`), `pgConnect`, `pgWith`, the calls: `query next skip each one maybe exec`, the getters, `ok err alive status affected encrypted setTimeout timeoutOnce close` |
| `src/core.clvr` | `Core`, what a connection holds; the five rules of "State"; the flight of one statement; `parse`, which reads the replies; `rowsStep`, the one place that reads rows |
| `src/rules.clvr`, `src/laws.clvr` | the functions without I/O (`mayRun`, `meets`, the time limits, `iterOk`, buffer sizes, digits and tags) and the laws about them |
| `src/options.clvr`, `src/error.clvr`, `src/params.clvr`, `src/row.clvr` | the options, the failure value, the parameters, the current row and its getters |
| `src/login.clvr` | startup and SCRAM; the only file that sees the password |
| `src/pump.clvr` | the loop; the only file that waits |
| `tests/` | `run.sh` and the suites it names; `parts`, `unit`, `fake`, `faults`, `live`, `wrong`, `table`, `many`, `bench`, `refused` |

`private` in 0.4.3 means "this file", there is no `internal val`, and an extension function takes no
visibility modifier. So `Pg`, `Row`, `Params` and `PgOptions` keep every field private and the
other files work through free `internal` functions defined beside the type (`rowTakeBuf`, `optHost`,
`parTypes` ..), and `Pg` has one private field of the internal type `Core`, which the other files
work on directly: a program can neither name `Core` nor reach it (the refused programs of
`tests/refused` show it). The methods on `Core` are public extension functions of a type nobody
outside can hold.

Buffers held in a record are taken out (`share()`, the record gets an empty one), worked on and put
back, so nothing is copied per call: the receive buffer and the spans in `parse`, the output buffer
in `build`.

## Failures and state

Three facts make up the state: is a failure still unseen (`failure` and `seen`, or a getter that did not
fit since the last `err()`: the row counts its misfits and the connection the ones `err()` has seen, so a
misfit after a seen failure is a new failure; `ok()` is a question and looks at nothing), is a result open (`inside`), and the transaction status the server last reported. The
rules, in the order in which a call that starts something asks them (`Core.guard`; the numbers are
`meets` in rules.clvr):

1. An unseen failure: the call returns false and sends nothing. The first failure is kept.
2. A copy: if the connection was used through a copy (`share()`) since, this one is refused and gives
   up (its `h` is 0; the socket is the other's). An `Atomic<U64>` that all copies share counts the calls.
   Whoever closes the socket writes `ENDED` into it, so that no copy is the current one any more.
3. Closed: `Closed`, no I/O.
4. An open result: `Busy`, nothing sent.
5. Then the call begins, and a failure that was seen is forgotten.

A refused call changes nothing of an open result: `affected` is set back behind the refusals (`guard`, `serNext`). When its failure is not looked at, the rest of the result is dropped for it, and then it is all that the program learns of the statement: so it takes over whether that one may have taken effect (`alsoRan`: where the
rest was read and no error came, where a loss or a FATAL lands behind it, and at `close()` with the result open). Inside a transaction a statement that worked counts, as for a getter that does not fit: its rows are there until a rollback.

No row is current from the description of the columns to the first `next()` (`NO_ROW` in row.clvr, for `query()`, `copyTo()` and the results of a series), behind the last one, and in a copy that was refused: the spans still hold the rows of an earlier statement, and no getter may find them.

`next()` asks the same in `Core.step`: a failure that is unseen keeps itself and drops the rest of the
result (reads it to ReadyForQuery); no open result is `State` (`Closed` when the socket is gone).
`skip()` reads and drops the rest of a result and acts in every state; `close()` says goodbye and
closes in every state and returns false when a failure was never looked at with `err()` or a result was still
open (its outcome was not read). `tests/table` runs every
call in every state (six states, four calls) against PostgreSQL and checks, after each,
that `skip()` then `err()` lead out: a query works or the connection is closed.

A failure that the server reports in the middle of a result is held back (`pend`) until the rows
before it have been given out: `next()` returns them, then false, then `ok()` is false. A fatal
error, a reset or a timeout while rows are still waiting in the buffer works the same way. A lost
connection with no rows waiting fails at once. `pgwire` errors are `TooLarge` (a length over
`maxMessage`), `Protocol`, or `Connect` while logging in; `Core.lose` closes the socket.

`mayHaveRun` is one function (`mayRun`, laws in laws.clvr): false only when the Execute never left,
or the server reported the error inside a transaction block (or for a plain statement), or the
server reported it, no other statement of the flight had completed, and the failed step was Parse,
Bind or Describe or the first word is SELECT, INSERT, UPDATE, DELETE, MERGE, WITH, VALUES or TABLE (a COPY to a file or a program has a rule of its own, see "COPY TO STDOUT"). A
`Decode` failure of a getter has `mayHaveRun` true: the statement had finished. Error text of ours
never has a parameter value or the password; the server's message may quote a value (class 22), and
`describe()` leaves it out.

## Time

Waiting happens in `Core.pause` only, with the poller and a deadline. The one wait that has no limit is the look-up of a host name: `net.connectTimeout` asks the system (`getaddrinfo`), which nothing here can interrupt: a slow look-up uses up the time limit of connecting but is not ended by it. A host that is given as an address avoids it. The limit of a query
(`timeout(ms)`, 30 s; `setTimeout`; `timeoutOnce`; `NO_LIMIT` is the one way to wait for ever, and
the program's choice) counts the time the loop spends on the query while it reads or sends, for the query in all (`charge`: the
time since the last count, so a server that never lets the client wait is noticed too; a call that waits
starts a new count, so the program's own time between two calls is not counted): a program that works for a
minute between two rows does not lose its connection, and a healthy result that is slower than the limit is cut. From the moment bytes of a call leave, the clock runs until the call returns or gives a row (`Core.leaving` starts the count at the send in `flight`, `fill` and the calls that send a piece of a series, not at the first look after it: a process that is not scheduled between the two loses nothing; tests/sendgap). While connecting and logging in
(`connectTimeout`, 10 s) the limit counts the clock, so a slow SCRAM calculation and a silent server
both use it. A timeout of a single flight sends a cancel first ("The cancel"); a series is cancelled once, and the connection stays where it can ("Batches, pipelines and scripts: the rules"); a login, a flight whose rest waits and a statement that ends a transaction close the connection with `Fail.Timeout`: `mayHaveRun` by the rules above.

The socket is non-blocking from the start (`watch` makes it so). `Core.sendOut` sends what the kernel
takes; when it would block and a flight is open it reads and parses what the server sends, then waits
for readable or writable. A server with 8 MiB of notices to write before it reads our 8 MiB parameter
therefore finishes (tests/faults `notices`); a server that never reads times out (`deaf`). Before
a flight is sent the idle socket is read once (`idleLook`): the end of the stream or a FATAL that
came while the program did nothing is found without sending anything (`mayHaveRun` false).

## Rows

`query()` sends one flight (Parse, Bind with every result in binary, Describe of the statement,
Execute, Sync, announced to pgwire with `pgwire_track`) and returns. `next()` only moves an index
while rows are ready; when they are used up `parse` reads the buffer once for at most 64 rows or
4,096 values (`rowsCap`), at least one: `rowsStep` takes whole DataRows of the width of the last
RowDescription into the spans, and `pgwire_next` reads everything else.

**The change-over to `pgwire_rows`.** `rowsStep` (src/core.clvr) is the only function that reads rows, and
`pgwire_rows` is called from that one place (a second call site in a program slows the whole). It takes
whole DataRows of the width of the last RowDescription at `buf[at, end)` into `spans`, two `U32` for each
column: the offset from `at` (the place where that call began) and the length, `0xFFFFFFFF` for NULL
(`colLen` turns it into `NULL_LEN` before any accessor reads it). When the message after the rows is
not a row of the right width, `rowsStep` returns what it took and `pgwire_next` reads what stands there,
as the message it is. `parse` can call `rowsStep` several times for one batch (notices between rows end
a call), so the rows of the second call have their offsets from another `at`: the row keeps one `origin`
for the batch (where its first call began), and the spans of a later call are shifted by the distance
`before - origin` when they are taken in (`parse`), so that a getter finds a value at `origin + span`.
tests/rows (the scripted server `srv2.pl`) compares every value of random results with notices between
the rows (the shift and the origin of `parse` are seen by nothing else); tests/parts has the origin as a row reads it; a wrong origin or shift gives wrong values and
no failure, which only a comparison of values sees. The CPU figure is measured
with it (`tests/bench`, `tests/run.sh --suite bench`, "Speed").

The bytes are not moved while a row can still be read: the receive buffer moves its tail to the
front only when `n` is 0 and `hold` is false (`makeRoom`); `one` and `maybe` read to ReadyForQuery with
`hold` set, and their row stays in place until the next call. The buffer is 16 KiB, grows for a larger
message up to `maxMessage` and what comes after it, and goes back to 16 KiB at the next flight when it
is over 64 KiB and empty. The output buffer is one buffer, reused, and goes back the same way.

A getter that does not fit marks the row (`bad`, the first column, and a message with the column and
the type's OID, never a value) and the connection fails: `ok()` is false, no later call is sent.

## Speed

The figure "client CPU for 5 million rows" is measured by `tests/bench` (a hand-written loop on
`pgwire_next` and one on `pgwire_rows`, the same loop with a poller, the clock and a deadline, the cursor, and the cursor
with a text copied) and `tests/bench.sh`: five programs, run once each in every round in an order that changes from
round to round, 13 rounds at least, and the ratios formed round by round: the figure is the **median of the paired
ratios** (a busy machine disturbs a ratio of medians more). Two yardsticks, and both are quoted:

- **1.15 against the hand-written loop with a deadline.** The plain loop can wait for ever; a client has to be able
  to leave, which takes a poller and the clock, and that costs the loop about 1.1 times by itself. The cursor is held to
  1.15 of the loop that has what it has. The cursor measured 1.05 of this loop.
- **2.1 for the cursor that copies a text, against the old loop (no deadline).**
- **Information, printed every time:** the old ratio, the cursor against the old loop without a deadline (1.16 to 1.31 before the
  getters were made cheaper; 1.12 to 1.23 after, 1.12 in the last gate), because that is the figure that says how fast the client is; the loop
  with a deadline against the old loop; the cursor against the loop on `pgwire_rows`.

The getters of whole numbers and of `float8` read a value with one check of the column, one of the span, one of the
buffer and one load: `rowShape` sorts the types into kinds once for each result (src/row.clvr). Measured in the
same rounds against the getters before (12 paired rounds, 5 million rows): the cursor 0.620 s against 0.664 s (median), the
text variant did not change (1.01 s against 1.02 s: the copy of the text dominates it). A getter of
another type is still a misfit and takes the slow way, which gives the message.

## Login

`pgConnect` checks the options, opens the socket, starts pgwire with the accepted ways
(`ACCEPT_SASL` for `scram()`, `ACCEPT_NONE` for `trust()`: there is no default and no other way),
and calls `login` (src/login.clvr), which holds the password as a `Secret` slice, the SCRAM state
and `ks`, a `Secret` array, and wipes all of them on every way out (`sasl_scram_wipe`). `pgConnect`
holds no secret, so the compiler erases the stack below `login` when it returns; `tests/scrub` shows it (Linux, in the default and the release build, which has several modules): after a login
it reads the process through /proc and finds none of the four keys of the exchange and no form of the password in the dead stack, and none of the keys in the other writable memory, and with
`--release --no-zeroize-secrets` it finds the keys, so that the scan is known to see (it cannot see registers, the 256 bytes at the stack pointer, or the caller's own password buffer). The password and
the keys appear in no other file but the pool's vault (src/vault.clvr; tests/run.sh greps for `Secret<` and `declassify` elsewhere);
the declassify sites are in clever-sasl and clever-kdf, and one in vault.clvr for the random numbers of a pool (`tests/declassify.expect`; see "The pool").

- `client_encoding=UTF8` and `DateStyle=ISO` go in the startup message, before the program's own
  settings; a server that does not report `client_encoding` UTF8 before ReadyForQuery, or reports
  another value later, is refused (`Protocol`, and the connection closed).
- SCRAM-SHA-256 only, without channel binding; the server must offer it. The server's signature is
  verified (`sasl_scram_server_final`) before its AuthenticationOk is taken: pgwire refuses an Ok
  after SASL that came without the final message, and `login` refuses one when `sasl_scram_verified`
  is false.
- The iteration count is read from the server-first message (`iterationsOf`) and judged by `iterRule`
  before clever-sasl starts the calculation: between the options' least and most (4,096 and
  1,000,000), and not more than 250 for each millisecond left of `connectTimeout` (this machine does
  about 1,180). The rule tells the two apart (`iterOk` is its answer to "taken or not"): a count outside the options is refused at any time
  (`Connect`), a good one for which only the time is too short is a `Timeout`. In a pool that makes the
  difference between a server that is away (`O_AWAY`, all pause) and a `take` whose time is over (`O_CUT`,
  nobody does): in a crowded pool it is the first in line who logs in, and he has the least time left. The same limits go to `sasl_scram_init`, which refuses again.
- `SCRAM_RAW_PASSWORD` is set, as PostgreSQL does: a password that SASLprep refuses is hashed as it
  is. The user name sent to SCRAM is empty; PostgreSQL reads it from the startup message.
- A refused method, an `ErrorResponse`, a lost connection: `Connect` (a time limit: `Timeout`), with
  the server's SQLSTATE and text where it gave them. The text is tamed (`tame`): control characters
  become `?`.

## What is proven

Laws about the functions of rules.clvr, by the kernel (`proof by bv`): `mayRun` (never false for an
unknown word at Execute, a lost connection outside a transaction or a flight that had completed a
statement; always false when the Execute was not sent or a transaction block was open and the server
reported it), the order of the checks of a call (`meets`: an unseen failure first, Closed before
Busy, a call starts only with no unseen failure, an open socket and no open result), the time limits
(what is left never exceeds the limit, nothing is left when it is spent, NO_LIMIT stays), `iterOk`
(below the least, above the most and too slow for the time are refused; the rest is taken), `iterRule`
(refused exactly when the count is outside the options, late exactly when only the time is too short), the
answer for a COPY (`copyMayRun`: false without a byte of its end, after a plain error and in a block; true otherwise), the letters of `pgCopyField`, the
buffer arithmetic (the tail keeps its bytes, a buffer never outgrows its cap and holds the message
it grows for) and `rowsCap` (1 to 64 rows, at most 4,096 values). One law is tested, not proven
(`tests/tested_laws.txt`): that a wait of a time that is left is never 0 ms; the solver times out on
64-bit division by a million.

## The gate

The suite `gate` runs `clever gate src/api.clvr` over the whole program, the dependencies included. Five checks must pass: `declassify` (the sites are those of
`tests/declassify.expect`), `unsafe`, `sorry`, `axiom` and `axioms`. `prove` refuses, as it always did: from outside, the gate shows laws as unproven that nobody claims to have
proven (two `ensures` of clever-pgwire, the `Eq` and `Ord` laws of `DateTime`, `Utf8Char` and our value types). `tests/gate.sh` judges the whole report: the exit code, each check once,
`prove` as the only refusal, and the laws not proven, which must be exactly those of `tests/gate.expect`. A gate that was killed, stopped early or lost a proof is a failure; eight broken reports show that.

The gate runs with `CLEVER_SIMP_BUDGET=15` (steps of `simp` for each law; the default is 1500). In CleverLang 0.5.0 the search for a proof of the standard library's `Ord.leTransitive<Bool>` does
not end and takes all memory, in every program with a derived trait or a `DateTime`. 15 steps end it, 16 do not. The budget leaves 14 more laws open than the 41 that were open before; each is proven elsewhere:

| Laws | Proven in |
|---|---|
| `Ord.leTransitive` of Bool, U8, U16, U32, U64, U128, I8, I16, I32, I64 and I128 (standard library) | `tests/gate/ord.clvr`, by the suite `gate`: the same statement over the library's own `compare`; for Bool the eight values are taken apart first |
| the loop invariants of `stringEnd`, `checkStrings` and `syncAhead` (clever-pgwire) | clever-pgwire's own suite, `clever prove src/api.clvr` without a budget |

**Memory.** The prover writes two models, the real one and one in which each proof is a `sorry`, and compiles both at the same time in two Lean processes (`runModel` in the source of 0.5.0); the audit compares them. For this program each takes about 3.6 GB, and both together no longer fit into 7 GB. There is no switch for it. `tests/gate.sh` names `tools/onelean.pl` as Lean (`CLEVER_LEAN`), which holds a lock over each run with `-o`, so that the second waits: 3.7 GB for Lean and the compiler together, 160 seconds. The model and what Lean makes of it go to the temporary directory, 0.4 GB; in a container `/tmp` is often in memory and counts against the limit, and with that 4 GB were not enough any more. So `tests/gate.sh` sets `TMPDIR` to a directory of its own on the disk; with 4 GB it then passes also when 300 MB of them are taken by something else. The lock belongs to the open file, which `exec` hands on, so it ends with that Lean however it ends. Models, arguments and the audit are the same, and so was the receipt, byte for byte, as long as both ways fitted into 7 GB.

When the library's law is mended, the budget, `tests/gate/` and these 14 lines of `tests/gate.expect` go.

## What is only tested

Everything that touches a socket, the clock or the server: the loop, the parse of the replies, the
rows, the login, the failure rules, the rule that a getter's misfit stops the next call. Against
PostgreSQL 17.12 (`tests/live`, `tests/wrong`, `tests/table`, `tests/many`), and against the
scripted server of `tests/fake` for what a real one will not do (`tests/faults`). The expected
values are the SQL's and the rules': no check takes its expected value from the code under test.
Each rule has a test, and each test was made to fail with a defect planted against it.

## Transactions

src/tx.clvr has the work on `Core`; src/api.clvr has `begin`, `commit`, `rollback` and `transaction` on `Pg`.

- **State.** `Core.begun` (begin() called, BEGIN not sent), the status of the server's last ReadyForQuery (`txLive`: T or E),
  and `ended`, a count of the times a flight ended a transaction (the status went from T/E to I, or the statement's own words
  end one, `endsTx`, with AND CHAIN, where the status does not say it). `ROLLBACK TO` is not an end: `endsTx` reads the words
  `ROLLBACK [WORK | TRANSACTION] TO` and says no. `status()` is `Open` while `begun`.
- **begin()** asks rules 1 to 4 (`guard`) and then sets `begun`; a transaction open or begun is `State`. `Core.build` puts
  `Parse(BEGIN) Bind Execute` in front of the next statement's messages, under the one Sync, and clears `begun` after the flight is
  built (a flight that could not be built leaves it). A dead connection clears it (`settle`).
- **commit()** begun: clears it, sends nothing. Open or failed: a flight `COMMIT` with `isCommit` set; true only when the
  tag COMMIT was seen (`committed`), no failure is held, and the status afterwards is I. The tag ROLLBACK is `Aborted` (for any
  statement but ROLLBACK and ABORT). For `mayHaveRun`, `executeSent` counts a COMMIT as sent as soon as one byte of its
  flight has left; the other statements keep the ordinary rule. `isRetryable()` needs `mayHaveRun` false.
- **rollback()** does not ask rule 1: it drops an open result (`drain`), forgets a seen failure and keeps an unseen one (the flight's
  own failures are refused by `fail`, which does not replace an unseen failure), sends `ROLLBACK` when the status is T or E, and
  when that does not lead out it closes the connection. In a stale copy or a closed connection it is false and changes nothing.
- **transaction()** `begin()`, the block, then `txFinish`: commit only when `r` and not (a result open, an unseen failure or misfit,
  `ended` changed, status E); the cases that refuse set `State` (result open, ended by hand) or `Aborted` (failed inside) unless an
  unseen failure is there already (the first stays); then `txRollback`. A transaction that the block ended itself with AND CHAIN is
  open again at the end and is rolled back.
- **Counting the end of a block.** `ended` also counts a statement whose answer was `Aborted` (COMMIT AND CHAIN of a failed transaction, tag
  ROLLBACK, status T). When `ended` changed, `txFinish` always fails (`State` unless a failure is unseen); a COMMIT that failed with the transaction still open is followed by
  `txRollback`; a closed connection is `State`.
  **`mayHaveRun` after a block** is true unless it is proven that nothing of it was kept: `blockKept` (rules.clvr, a law for each way out) is
  the one place that decides it, for `transaction`, `pool.use`, `pool.transaction` and `pgWith`. Proven is: the block's own connection stands there, the copy
  there was the last one used and was not given back, `kept` has not moved, and no transaction is open. So a 40001 in the block or at the COMMIT, also with the
  block's own `rollback()` behind it, stays retryable. The rule only raises the flag: a failure that says it by itself keeps it.
  `use` and `pgWith` note `kept` before the block and compare it before the connection is given back or closed, for the reset is a statement too. A flight, result or series left unread (`unread`) may have stored something and counts: `close()` says so itself, since 8d also when another failure is unseen already, such as the `Busy` of a call made while the result was open, so `unread` is a second net there; a transaction left open does not: no COMMIT
  was sent, the socket is closed without a ROLLBACK, and the server undoes it. So nothing hangs on an answer there.
  One block can lie in another: what the inner one found stays on the connection for the outer one, though the failure was looked at in between. `stale` says for good that this copy is not the last one used (the
  ghost is cleared where it is closed), and `txFinish` counts in `kept` when it raises the flag.
  **Another connection in the block's place** (`txOther`) is `State` with `mayHaveRun`, whatever is unseen on it: its counters and its
  failure say nothing of the one the block was given, which may have committed. Whether it is another one is asked of `who`, an atomic that only the copies
  of one connection share (`sameConn`: count through the one that was kept, read through the one that stands there), never of a number: a handle's
  number is given out again, and a connection that went back to its pool comes out with the same handle. The pool asks the same (`poolEnd`).
  The one that the block was given is closed then, once (`poolCut`), by `transaction()` and by `pgWith`: nobody is left who would lead it out of its transaction.
  The socket a copy took over is kept
  as `ghost` when `current()` gives it up, and `transaction()` closes it, unless the counter says `ENDED`: then a copy has closed it.
  A socket is closed in two places, `settle` and here, both write `ENDED`, and here it is asked first. That matters because the number
  of a closed handle can be the next connection's at once (with `--via-c` it is): a second close, or a statement of a copy that still
  took itself for the current one, would hit that connection (`closeonce`: 12 and 15 of 33 cases without the one or the other). The tag COMMIT seen
  (`committed`) makes every later failure of the flight `mayHaveRun`. `int8()` reads the oid (unsigned, in the slow path).
- **`kept`.** `kept` counts the flights that may have kept something: a statement outside a transaction that ran or whose
  error says it may have (`MSG_READY`), a COMMIT that was taken, and a lost connection with the flight open (`noteLost`: a statement outside
  a transaction that `mayRun` allows, or a COMMIT of any spelling of which a byte has left). `transaction()` compares it before and after the
  block: a block that ended its transaction itself has `mayHaveRun` true only when it changed (an honest 40001 followed by the block's own
  `rollback()` is run again); a connection given up for a copy is `mayHave` always. `committed` is cleared at the end of `txCommit`; `txFinish0` calls
  `current()` first, so that a copy that took over is found before anything is read.
- **close()** in a transaction is `State` (the server rolls it back at the Terminate).

**The test run.** `tests/run.sh` runs five lanes side by side (suites without tight time bounds, each with its own server, port, build
directory and log, and an exit code that turns the run red), then `live`, `tx`, `rows`, `faults` and the other suites that run alone, one at a time; `--full` adds, at the end and each alone, `gate`
(see "The gate") and the benchmark, which repeats only when a limit lies between the quartiles of its ratio.

## The statement cache

src/cache.clvr holds the table and the rules without I/O (`Cache`: parallel lists of hash, key, name, last use, parameter types and pin; a ring of 128 hashes of statements
used once; the list of names owed a Close; the flight's state). `Core.build` decides the way of each statement: **hit** (key found: Close*, Bind(name), Describe P, Execute, Sync), **new**
(second use, or forced: Close*, Parse(name), Bind, Describe S(name), Execute, Sync, after evicting for room by number and by bytes), **prepare** (Parse, Describe S, Sync), or **as before**
(unnamed). `parse` reads the events: ParseComplete number `parseAt` of the flight inserts the entry (so BEGIN's own Parse is not it); ParameterDescription gives the entry its parameter types;
CloseComplete counts, and at ReadyForQuery that many names leave the list; the tags `DISCARD ALL` and `DEALLOCATE ALL` clear the table. `tryRepeat` (pump.clvr) runs when a flight is over and the error is Server at Bind (66) of a hit or of a new entry, or at the Describe (68) of a new entry or a prepare(), with no row given out. **Any** such error
forgets the entry (its Close is owed; a pinned entry leaves its *mark*, see below); 25P02 (the transaction had failed already) and 57014 (a cancelled statement: ours, or the server's own) say nothing of the entry and leave it, in a single flight and in a series alike; and after the time limit has struck, nothing is sent again (no repeat for 0A000 or 26000: the grace time sends cancels only). The repeat of a cached statement is sent only while the call has time left (its total, not the time since the last byte: a client that was stopped and finds the answer at its last look starts nothing); the entry is forgotten all the same, and the server's failure is the call's, `mayHaveRun` false. A statement that begins with DISCARD or DEALLOCATE makes the client forget all its entries before the next call, whatever came of it (it can fail half way: the server drops the prepared statements first, the temporary tables later); the Closes that were owed stay owed. The repeat is for 0A000 and 26000 only (and for a 42804 of a new entry whose types were asked for in the same call: "Asked for its place"), when
the flight was alone and no transaction was open or begun (`rOk`), once for the call (`repeated`): the statement is sent again as a new entry (a pinned one comes back pinned through its mark). It does not use up an
`uncached()` that the program said after `query()`. The loops that read a flight (`drain`, `step`, `singleRead`) call `tryRepeat` for it. `prepare()` never sends an Execute (`build` refuses a prepare flight that is not Parse
and Describe); a hit is pinned and nothing is sent; with no room, or after `uncached()`, or for transaction control, it fails with Config; a prepare() that fails leaves no pin and no mark. **Marks**: the pin belongs to the key; forgetting
a pinned entry for any reason (an error at Bind, the repeat, DISCARD ALL) keeps the key as a mark; the next use enters at once, pinned, in the place its mark kept (marks count in the limits); only `closePrepared()` ends it, and it
clears the pin of an open flight of that key. **Transaction control is never an entry** (`txControl`: COMMIT, ROLLBACK, BEGIN, START, SAVEPOINT, RELEASE, PREPARE TRANSACTION ..): a server or pooler that lost them would fail every later transaction.
**The text behind PgBouncer**: a pooler that keeps its statements by the text of the SQL finds the old, stale one after a DDL. Two numbers on the connection: `last` only rises and numbers each new text, `cur` is the number
the ordinary named Parses carry (0: the original text). A text with a number is the SQL, then `\n-- r<16 hex digits of the connection>_<number>`. A 0A000 at Bind (Describe of a prepare) sends the repeat with `++last`; when its Bind
(Describe) goes through, `cur = last`; when it meets 0A000 again (a planner that always refuses, such as a FULL JOIN with a condition that can be neither merged nor hashed) or the connection is lost, `cur` stays. Where no repeat is allowed
(inside a transaction) `cur = ++last` at once. 26000 changes neither. A syntax error's position is capped at the number of characters of the caller's SQL plus one, so the comment never shows in it. Names: `c` + 16 hex digits drawn at connect +
`_` + a counter. The pooler's `pgbouncer.*` parameters (login and later) go to `notePooler`; `cacheAllowed` is the rule (proved in laws.clvr).
`cacheHashMask(m)` is a seam for the tests (a forced hash collision). Values: src/values.clvr (`text()` of uuid, date, timestamp, timestamptz, numeric from binary).
Behind PgBouncer 1.24.1 (tests/pooler.sh) the cache works with tracking on and in session mode; with `max_prepared_statements = 0` it meets 26000 (hidden by the repeat outside a transaction; inside one about a third of short transactions fail, no connection is lost); and a DDL that changes a result type heals with the text numbers above, also for a statement used only in transactions and for a client that logs in after it (the pooler suite's `ddltx`). 1.24.1 sends no `pgbouncer.*` parameter; 1.26.2 announces the 0, the cache is off then, and no 26000 comes (the suite looks at the named statements that the server holds, and expects what belongs to the announcement).
Gain (tests/cachebench.sh, median of paired rounds): it depends on the machine: about 20% on a quiet ARM64 laptop (33.8 to 27.0 microseconds for a lookup by key), 41 to 49% on a loaded x86-64 machine.

## Batches, pipelines and scripts

src/series.clvr (the calls, the sending in pieces, the walk that says whether something may have run) and `Core.serParse`, `serFinal`, `serTxStep` in core.clvr (the events). A series is built and sent in
pieces: `Ser.q` holds the statements compactly (`Qa` in params.clvr: one buffer for the SQL, one for the values, one for the types, and 32-bit offsets); at most WINDOW statements are without an answer at one time
(WINDOW is QUEUE less 8: pgwire's queue is a `Buf<U64>` of QUEUE words, one per request, taken out of `Core` for each call so that it is not copied) and a piece is about 32 KB (PIECE, which bounds `out` for ordinary statements; a larger statement is a piece of its own). A batch ends with its Sync, a Flush follows
each piece before it (the server keeps its answers until a Flush or a Sync); a pipeline has a Sync in each request; a script is one Query message. **A new piece is built only when it is worth a send** (`serWorth`): when half of the window is free, or all that is left fits in the free places, or the statements that fit make about PIECE bytes. With the window full, every answer would otherwise free one place and send one statement with a Flush of its own. It cannot stall: what is outstanding is answered without anything more being sent (each piece ends in a Flush or a Sync, a pipeline's statements each carry their Sync, the Sync of a failed batch is sent before this is asked), and with nothing outstanding a piece is always built. The facts of the statements that are out (the end of their Execute, their names) are kept in a ring of `Ser.ring` places: the number of statements of the series, at most WINDOW.

**The send never waits and never reads.** `serKick` sends what the kernel takes now of the piece in `out[0, restN)` from `pushed`; what is left is the rest. `ser.base + pushed` is what has left, which is what
`serLossKept` uses: a statement whose Execute has not left whole did not run. While a rest waits `serTop` builds nothing (no piece, no Sync, no Flush) and only tries the rest once. `fill()`, the one
place where a series waits, waits for readable or writable while a rest waits, kicks the rest each time, and gives up on the deadline of the call. Reading has natural back-pressure: `fill()` runs only when the
parser stopped for want of bytes (`Core.need`), so the receive buffer holds one message in the making plus one receive. The old bounds are gone with the blocking send: a check on unread answers and a
bound on unanswered requests existed so that a send did not block; the rule that a statement larger than a piece goes only when nothing is outstanding too. `serToReady` needs no special
path: the rest goes out whole (the loops call `serTop` and `fill`) before the Sync or the ROLLBACK, or the connection is closed inside the time limit. Single flights (`sendOut`) are as they were.

Three invariants of the sending, each with a test. (1) **`fill()` never waits for readable alone while the series still has something to build**: when its kick has sent the rest whole it returns true at once, because
only `serTop` builds the Sync of a failed batch and the next piece (`serieshg`, and `seriesclose` kind 8 for a rest that ends in a Flush whose answers have all come, with no failure at all). The bound of
`serTop` is 64 pieces: every turn builds at least one statement, so a return at the bound always leaves 64 outstanding statements whose answers wake `fill()`. (2) **After a cut message no byte may
follow, on any path** (`seriesclose`): `Core.shut` writes no Terminate while a rest waits (the bytes would complete the message and the server would run it), `lose()` writes nothing, and ROLLBACK, the repeat and a
Close owed are single flights that run only when no series is open. (3) **A connection does not keep what a large statement needed**: `out` goes back to its first size when a piece is out (`serKick`), and the statements of a series that is over (`Ser.q`) are dropped when they are
larger than RECV_KEEP (`serFree`), as the receive buffer goes back (`seriesmem held`).

`serParse` stops at the end of each result (`rend`): a batch's and a script's at CommandComplete or the server's error, a pipeline's at ReadyForQuery. Which statement an event belongs to is `ends` (statements
whose end was read): all events of one statement come after the end of the one before. The state "inside a transaction" (`Ser.inTx`) follows each CommandComplete by the statement's SQL (a
script: by its tag), `kept` and `ended` count when the statement is read; a pipeline takes the state from the status byte of each ReadyForQuery. mayHaveRun of a series has ONE rule, `keptAfter`/`workAfter`/`keptEnd` in rules.clvr (laws in laws.clvr), over the facts of each statement: its class (`stmtClass`: plain, may commit by itself, COMMIT, ROLLBACK, BEGIN), whether an
explicit transaction was open before it, and its outcome (worked, error of the server, left without an answer). `Core.serKeep` folds a statement when it is read (`serTxStep`, the error branch of `serParse`); `serKeepEnd` folds the
end of the implicit transaction of a batch or script; `serLossKept` is the same fold over the statements that left without an answer (and the Sync that has left), and is the only place that a loss asks (`noteLost`, `mayRunNow`, `shut`, and the parser through `serLossPlace`, which places a loss that is in phase LOSS). The error in `pend` counts for statement `pend.query` and for no other. False means evidence that nothing was kept; everything else is true (README lists what is true although nothing was kept). A lost connection is
in phase LOSS first: what had come is parsed to its last whole message, in the parser and nowhere else, and where it finds no further whole message the loss is placed (`ends` at that moment, the
last statement for a batch whose tags were all read), counted (`kept`, mayHaveRun) and reported (`serLoss`); a statement whose ErrorResponse was read and whose ReadyForQuery was not is
answered with its own failure and the loss is the next place's. `fill()` is called only when the last parse stopped for want of bytes (`Core.need` is not 0), never because it stopped at its own
limit of 64 rows. The rule by positive evidence, one table:

| | a result ends well | the series ends well |
|---|---|---|
| pipeline | the statement's own ReadyForQuery (a deferred trigger can still fail after the tag) | the last statement's ReadyForQuery (`Ser.ready`) |
| batch | its CommandComplete: "worked, not yet committed"; the last result only with the ReadyForQuery | the ReadyForQuery of the Sync (`Ser.ready`) |
| script | its CommandComplete, the same meaning; only the end of nextResult() and finish() speak for the whole | the ReadyForQuery (`Ser.ready`) |

`serEndOfResult` without the end of the result read and without a failure is itself a loss. `nextResult()` is false with ok() true, and `finish()` true, only with `Ser.ready`; otherwise they say
the loss (or the first failure) every time. `rollback()` and the end of `transaction()` end an open series (phase ENDED): nextResult(), endResult() and finish() are false with State until a new series
starts, mayHaveRun true when anything of it was kept or may have been. A series becomes over in one place, `serSetOver` (after the loss is placed: the phase is never OVER while it is LOSS), which also calls `serOverKept`, from finish(), rollback(), the end of transaction(), close(), a loss and the read to the end.
Which series the calls speak for is decided in one place, `Core.guard()` (`serOver`) and `serStart`: while no series is open any call that starts something ends the claim of the last one (phase GONE, with
mayHaveRun as it stood), a start that fails before a series is made leaves phase REFUSED with the start's failure, and a start refused with Busy leaves the open series alone; `serGone` answers the three calls from
these phases (ENDED keeps its own message). The statements of a series use entries that exist and make none. The rules are tested in tests/series*.

## The cancel

Where the limit ends a call (`expired`, `pause`), `Core.atLimit` (strike.clvr) decides. With no grace time, in a series, in a login, with no flight open or with the flight still being sent it closes as before (`lose`). Otherwise: (1) the LAST LOOK, one for each
flight (`cancel.looked`, cleared by `flight()`): a receive without waiting that parses nothing; if bytes came, the caller's own loop parses them as always (nothing in strike.clvr parses rows that the program may still get) and the limit is looked at again when it asks for more;
nothing came, or the look is used up: `strike`. From here the call never says success, with a cancel sent or not (a ReadyForQuery without an error is a `Timeout` that says the server finished it); (2) `mayCancel` (rules.clvr): the key is known, a flight is out whose end was not read, no rest waits, nothing outstanding ends a transaction, the handle is current;
if not, `lose`; (3) `cache.rOk = false` (a 0A000 or 26000 read now must not send the statement again) and the row that `one()` holds is let go; (4) each round: receive and drop what came (nothing is sent after a message that says the flight is ending: an
ErrorResponse), send the cancel on a socket of its own (`cancelRun`: the address of the first connection, the 16 bytes sent whole, then read to the END; clean only for an orderly end; its handle and poller are closed on every path), read the first
connection for the pause of 50, 100, 200, 400 ms .. (`readUntil`), all inside the grace time that counts from the strike; (5) `cancelOutcome` and `staysOpen` give the failure and whether the connection lives. One call: the strike, the cancel and the reading
to the end happen inside it, and the flight is over when it returns. A ReadyForQuery without an error after our cancel is a `Timeout` with `mayHaveRun` true, never a success (a commit whose wait for a standby was cut looks like one, with the notice
switched off). A series is struck by `strikeSeries` (the same last look first): ONE cancel (`mayCancel`: no rest of a piece waits, `serEndsTx`: no outstanding statement ends a transaction, a script has no COMMIT, END or PREPARE as a word anywhere), and nothing is read to the end
inside the strike: the results that the program may still get stay where they are. Whether the series can stay is known at the strike whatever the cancel connection will do (it can only make a usable series unusable), so when it cannot, the wait for the end of the cancel connection is `closeWaitMs(grace)` (a second at most), not the whole grace time. `usableAfter(kind, ..)` then says whether the series is read on by the program's own calls (`wall` and `deadline` hold the grace time; at its end `atLimit` closes the connection) or the connection is closed now as a lost series
(`lose`: what came is parsed, the loss is placed at the first statement without an answer, `total` is never changed). `serParse` turns the 57014 that follows our cancel into a Timeout (a pipeline: the first one from the statement that was the first unanswered at the strike, `firstAt`, on; a batch and a script have one failure only, and their answers wait for
the Sync or are one message). After our cancel went out a series says success for nothing that was unanswered at the strike (the same reason as for a single call): in a pipeline the server is often further than the client had read, so our cancel can hit a later statement than `firstAt`: EVERY 57014 of a statement from `firstAt` on is the `Timeout` (the server signals the process twice for one CancelRequest, so one request can stop two statements, with good ones between them); a statement from `firstAt` on that ends with a ReadyForQuery and no error before the first 57014 (`cancel.seen57` says it was read) or with no 57014 at all is a `Timeout` with `mayHaveRun` true and the text of a finished statement ("it may have taken effect"), at its place; behind the first 57014 a statement that ends without an error is what the server says: the second signal can have cut the wait of a standby for it, and then it is told as a success, it is committed on this server, and the server's warning is in `notice()` (a 57014 read before our cancel stays a server's). The place of the failure of a batch is its last statement, of a script the last statement that ended (`ends - 1`, 0 when none). A series that was told such a `Timeout` has `finish()` false (`cancel.finAfter`, beside `srv`), seen or not, so a `transaction()` whose block returns `finish()` rolls back; a `commit()` that the program calls itself after it has seen the failure stays allowed; a batch, whose Sync is answered without an error, and a script give the results of their single statements and end in a `Timeout` with `mayHaveRun` true (`finish()` is false; `kept` counts as for a flight that ended); the connection stays usable. An ErrorResponse goes as above. There is no resend for a series: a swallowed cancel ends in a closed connection at the end of the grace time.

## The canceller

`Pg.canceller()` is a plain value (`PgCancel`, cancel.clvr) for another task: the address of the server (noted at the login from `peerAddr`, so that a name that is looked up again cannot lead elsewhere), the process, the key
(private: no string, no failure, no log has it) and five atomics that the connection shares with its copies and handles: `live` (1 from the login to the end of the session; `settle` stores 0 and clears the key), `running` (the number of the call whose flight is out, 0 for none: every call of the program that really starts has a number from a counter that the copies share (taken at the end of `guard()`, after every refusal, and at the ROLLBACK of `rollback()`: a refused call changes nothing); `noFlight()` takes it away only if it is the current copy's own call: a stale copy has the same number and leaves it alone), and `begun`, `ended`, `gave` for the requests of the handles. `cancel()` reads `running` FIRST (the call it is entered for), counts `begun`, and sends only if `running` still holds the same number; otherwise
`ended + 1` and false, so that a flight that starts meanwhile finds the request under way; no flight or no session: `ended + 1`, nothing sent. Otherwise it sends the request (`cancelOn`, the same function as the time limit's cancel: 16 bytes, read to the
end) and counts `ended` for a clean end or when no connection was made, and `gave` for any other end. Before every flight (`flight()`, `serStart0`) `cancelsQuiet` asks `cancelGate(begun, ended, gave)`: 0 go, 1 wait (a nap of 1 ms, bounded by
the limit of the call: at the limit `lose(Timeout)`, nothing was sent), 2 close the connection (a request that was given up: whether it will still reach the server is not known). The next statement is therefore never hit by a request that
began before it was out; a request that begins after is a request for it. What the cancelled call says is the server's own 57014; why, and what the other clients do, is in README.

## Notices

A notice (a NoticeResponse: `RAISE NOTICE`, a WARNING, "skipping") is no failure and changes no result, wherever it arrives: between the rows of a result, in a batch or a pipeline, while a rest of a piece waits,
while logging in, while the connection is idle. `parse0`, `serParse` and the login keep it in a ring (`Notes`, notify.clvr) and read on; a notice longer than `maxMessage` is a message like any other and ends the
call with `TooLarge`. The program reads them with `db.notice()` (the oldest first, null when there is none) and asks how many were dropped with `db.noticesLost()`.

**Why a queue that the program reads.** Other clients give notices to the program in four ways. libpq calls a function that the program has set (`PQsetNoticeReceiver`, by default one that prints to stderr), and
pgx does the same through `OnNotice` of its configuration: the function runs inside the library's read loop, so what it may do is limited (it must not use the connection) and an exception or a block in it is the
library's problem. tokio-postgres hands them to the task that drives the connection, as messages of a stream that has to be polled, and what is not polled is dropped. JDBC collects them as a chain of warnings on the
connection or the statement (`getWarnings`), which grows until the program clears it. This library has no callbacks inside its loops (every loop is bounded by the wall and by the limit of the call, and a function of
the program in it would be outside both) and no task to poll; a queue that the program reads when it wants to is what fits, and, as in JDBC's chain and in the lists of some Python drivers, it needs a bound.

**The bounds.** Count: 64 notices (`NOTICES_MAX`). Bytes: each message is cut at 8 KiB (`NOTICE_TEXT`), at a character (a cut inside one would make the text unreadable), the severity at 64 bytes and the SQLSTATE at 5 (the protocol's own length), so the queue holds at most 64 x (8,192 + 64 + 5) = 528,704 bytes of text, about 530 KB with the strings' own overhead. When
the room is full the OLDEST notice is dropped (the newest say what is happening now), and it is counted. The program learns of it by `noticesLost()`: the number dropped since it last asked (asking sets it to 0).
Severity is the server's own word (`V`, in English), or the localized one (`S`) when there is none; SQLSTATE and message follow. The tests: `tests/notices` (the bounds, the cut, rows, series with the cache off and on, a
flood of 200,000 on a heap of 64 MiB, a notice over `maxMessage`, the login with a scripted server, the shapes with a large rest, also with the wall raised by `tests/serieswall.sh`).

## Listen and notify

`listen()`, `unlisten()` and `notify()` are ordinary calls (`guard()`, one flight, never cached): `LISTEN "name"` with the name as an identifier (`quoteIdent`: a double quote doubled), `SELECT pg_catalog.pg_notify($1, $2)`. The name is checked before anything is
sent (`channelOk`: 1 to 63 bytes, no zero byte: `Config`), and `listen()` is `Config` when the pooler announced transaction or statement mode (`poolTx`).

A NotificationResponse is read like a notice, by every loop that parses (`parse` and `serParse`: between rows, between the results of a series, in the strike's last look, `takeAll` and `readUntil`, the grace time, behind a 57014, during `rollback()`); it changes nothing
of the call that reads it (no `ends`, `rend`, `ready`, `kept`) and is kept in `Core.nots` (`noteNotification`): a queue of records in the order of arrival, each costing its channel and payload plus 64 bytes, at most 1 MiB (`notFits`, three laws).
From the first one that does not fit, `dropping` is set and every later one is dropped and counted (`lost`), until `notification()` has given out the kept ones and reported the number (`notLoss`: `TooLarge`, `mayHaveRun` false): a notification that fits after a drop would
be given out behind a gap that nobody has told of. `close()` with a loss not reported is false (`State`, in `shut`), also when the `LISTEN` was said by `exec()` and the notifications were never read (more than 1 MiB of them: `close()` and `pgWith()` then say `State`); kept ones that were not read, below that, do not count. A copy made by `share()` that `transaction()` closes loses what it had kept (`nots` is emptied when the copy is refused), and no number is told: the failure is `Closed`.

`notification(ms)` (`waitNotification`) is the first call that waits without a flight and without a failure at its end. It goes through the claim rules of every call (`callStart`, `serOver`, `blocked`, `current`), takes no call number and does not set `running`, so a
`PgCancel` finds nothing to cancel; a `timeoutOnce()` or `uncached()` said before it is used up, `ms` is its limit. Order: an unseen failure; a kept one (also with the connection closed: a stale copy is refused before, `current()`); the number missing; `Busy`; `State` (a transaction is live
at the server, or the BEGIN of begin() failed; after begin() alone nothing was sent and it may wait); `Closed` with the SQLSTATE of the FATAL that ended the session (`nots.deadCode`); else the loop: `idleLook` (read and parse what has arrived), look at the queue, `waitFor` (the same wait as
every other loop: `WAIT_WALL` lands the failure as `pause` does, `WAIT_LOST` is `Closed`), until the time is up. It lets go of the row that `one()` keeps (`letGoOfRow`) only when no result and no series is open: with one open the call touches nothing of it (not the row, not the buffer, not `affected`, not the failure state): it gives a kept notification, else the number that is missing, else says `Busy`. The channel and the payload are kept byte for byte (`lossless`: valid UTF-8 as it is, each invalid byte U+FFFD; `tame` is for texts that go into failures and logs). PostgreSQL never sends a channel or a payload that is no valid UTF-8 to a client with `client_encoding` UTF8: in a database with the encoding SQL_ASCII the server checks the text on its way out and ends the listening session with FATAL 22021 (one such `pg_notify` ends every listener of the channel; the client reports the FATAL, and a new login has to listen again). The replacement by U+FFFD is the client's own guard against a server that sends such bytes anyway, and against a message cut by the proxy; a surrogate, an overlong form and a lead byte without its followers are each replaced.

| loop | where | bound | what ends it |
|---|---|---|---|
| the wait of `notification(ms)` | `waitNotification` | `ms` (capped at `MS_CAP`), and the wall of the loops: a turn that waited and made no progress is idle (`wallTurn`) | a kept notification, the time, a FATAL or the end of the stream (`idleLook`), the wall |
| `notification(0)` | the same, no `waitFor` | one turn | it has no loop |
| the parse of a NotificationResponse | `parse`, `serParse` | the bytes that are there | no loop of its own |

## Speed against libpq: the table

`tests/speed.sh` runs the same work with this client and with a small C program on libpq 17 in pipeline mode (binary parameters and results, every value decoded and checked); the statement is `SELECT v FROM kv WHERE k = $1` with random keys over 100,000 rows.
The figures are the medians of 7 paired rounds of 2 s on ARM64, PostgreSQL 17 on the loopback interface; CPU is the user and system time of the client process with the CPU of a run that does no work taken off.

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


## Planted defects: what each rule has against it

Each rule of the time limit, the handle, the cache and LISTEN has a test that was made to fail with a defect planted against it. One line each: what was planted, which suite is red.

| the defect | red in |
|---|---|
| no last look at the limit; a result that arrives at the limit is lost | `cancel` (rows) |
| a cancel is sent for a COMMIT, END, PREPARE or ROLLBACK that is out (single, batch, pipeline), or for a script with END or PREPARE as a word | `cancel`, `cancelser` |
| a cancel is sent while a rest of a piece waits to go out | `cancel`, `cancelser` |
| the grace time is not set, or counted twice, for a struck series; a series that can stay waits only a second; a series that cannot stay waits the whole grace time | `cancelser` |
| a pipeline is struck like a single statement; the first unanswered statement is one too high; only the first 57014 is a Timeout; the marker of the first 57014 is left over for the next series | `cancelser` |
| what a struck series finished without an error is told as success (statement, batch end, script end, a statement that had failed); `finish()` true after it; a flag left over for the next series | `cancelser`, `listen` (standby cases) |
| the place of a script's failure is 0 | `cancelser` |
| the end of the cancel connection is not clean and the connection is kept (single flight, series) | `cancelkill`, `cancelser` |
| a cancel connection that was given up counts as not begun; the next flight does not wait for a request under way | `canceller` |
| no call numbers; the request is sent to whichever call runs after a delay; `rollback()` takes no number; a refused call takes a number | `cancelrace`, `cancelgap`, `canceller`, `cancelmodel` |
| a stale copy ends the flight of the live one, or gives out what it had kept; the socket of a copy is closed and the handle still sends | `canceller`, `listen` |
| the copies do not learn that the socket was closed, by `settle` or by `transaction()` | `closeonce` |
| a struck block is called Open instead of Failed | `cancel`, `cancelmodel` |
| the statement is sent again after the limit struck, after a late look, or after the server's own 57014; a 57014 at Bind forgets the entry or makes the next text a new one | `cancel` |
| a DISCARD or DEALLOCATE that fails (single call, series, script) does not make the client forget its entries; the tag DEALLOCATE ALL does not | `cancel`, `notsleak` |
| the cut of the time of a request is wrong | `obligations` (laws) |
| the channel is not quoted; a loss of notifications is not reported; later ones are kept after a drop; one is dropped from the front; the closed session is said before the kept notifications; `notification(0)` waits | `listen` |
| the queue of notifications grows for good while one is always left behind | `notsleak` |
| `notification()` throws away an open result, changes the payload, does not use up `timeoutOnce()` and `uncached()`, keeps the row of `one()`, or says that something may have run | `listen`, `notsleak`, `cancelmodel` |
| a DISCARD in a series is not noted | `notsleak` |

## What the library does not have

No TLS or channel binding, no typed rows out of a COPY. `Row.text` refuses a type made in the database that nobody has learned and proposes `::text`.
No TLS: `encrypted()` is false and `pgConnect` needs `plaintext()`. No Unix sockets and no keepalive
(Net has none): the default time limit of 30 s is what notices a peer that vanished.


## State and its evidence

A state taken for granted where no message showed it was the kind of defect that the tests found again and again. This table says, for each piece of state that the client keeps, which message or event sets it, which clears it, what is
assumed while the evidence is missing, and to which side that errs. There is one function for each piece; a single flight and a series that mean the same use the same one. A row without evidence is a defect.

| state | set by (evidence) | cleared by (evidence) | assumed without evidence | errs toward | function |
|---|---|---|---|---|---|
| **inside a block** (`inTx`, `block`, `txLive`) | the status byte T or E of a ReadyForQuery; the tag BEGIN / START TRANSACTION of a statement that was answered | the status byte I; the tag COMMIT / ROLLBACK (ABORT, END, PREPARE TRANSACTION) answered. **An ErrorResponse of a COMMIT-like statement says nothing**: a deferred constraint at the COMMIT ends the block, but `COMMIT foo`, `ROLLBACK foo`, `COMMIT PREPARED` in a block and a name too long for PREPARE TRANSACTION fail and leave the block OPEN (status E); only the status of the ReadyForQuery that follows says which (`ser.unsure`: inside is unknown until then, and what is assumed meanwhile is outside: kept) | **outside**. A BEGIN that was not answered does not open a block (a pipeline that carries it as a statement is not protected by it). The BEGIN of begin() is sent alone in front of a pipeline and a script, and its answer is waited for; in front of a batch and a single flight it goes under the same Sync, so a failed BEGIN skips all of it | true (kept is counted for what ran outside) | `Core.txLive`, `serTxStep`, the READY branches of `parse` and `serParse`, `serFinal` |
| **block ended** (`ended`, for transaction()) | the tag of an ending statement (COMMIT, ROLLBACK, ABORT, END, PREPARE TRANSACTION; with AND CHAIN too), or a ReadyForQuery that says I while a block was open: either, counted once (an ErrorResponse is no evidence) | a new transaction() | not ended | the block is committed only when nothing is wrong, so the error is "false with a failure" | `blockEnded(was, now, tagEnds)` (rules.clvr), used by the single flight and by the series |
| **the tag ROLLBACK for a COMMIT-like word** | evidence of a rollback only when a block was open (`inTx`): a COMMIT of a failed block is answered ROLLBACK. Outside a block a batch answers PREPARE TRANSACTION with ROLLBACK and a warning and **commits the statements before it** (tests/tagtable: the table) | - | for a script, which sees only tags: ROLLBACK and ABORT outside a block undo the implicit transaction (17.x: yes); PREPARE TRANSACTION is its own tag | kept | `serTxStep` |
| **kept** (`kept`, `ser.keptNow`) | what may have taken effect: a statement outside a block that worked or left (pipeline, CALL, DO ..), any COMMIT that worked or left, the end of an implicit transaction that did work | nothing clears it | a statement that left without an answer may have kept; only positive evidence says false (an answer of the server that is an error of a plain statement; a statement that never left whole; inside a block that is undone, but not a COPY to a file or a program) | true | `keptAfter`, `keptEnd`, `serKeep`, `serLossKept` |
| **work not committed** (`ser.work`) | a statement that did something in the implicit transaction of a batch or script | a COMMIT, ROLLBACK, an error (the server undid it) | none done | kept | `workAfter` |
| **BEGIN owed** (`begun`) | begin() | the BEGIN flight (alone, or under the Sync of a batch or single flight); commit()/rollback() before it | not owed | - | `txBegin` |
| **BEGIN answered / failed** (`beginFailed`) | an ErrorResponse for the BEGIN: the BEGIN alone in front of a pipeline or script, or a flight that carried it and ends with the status I and a server error | rollback() (true, nothing to send), commit() (false) | the block is open | **the block stays failed on our side**: status() is Failed, every call that starts something is State with mayHaveRun false and sends nothing | `guard`, `txRollback`, `txCommit` |
| **the course of a series** (`ser.phase`, one value: NONE, RUN, LOSS, OVER, ENDED, GONE, REFUSED) | RUN: a start that worked; LOSS: the connection was lost and the bytes that came are not parsed yet (lose()); OVER: the last ReadyForQuery was read, or the loss is placed; ENDED: serEnd (an exit); GONE: another call came after OVER; REFUSED: the start was refused | a new series | RUN | true | **one function ends a series, `serEnd`** (`serEndShut` for close(): no I/O); every exit calls it FIRST: finish() with any unseen failure, rollback(), the end of transaction(), close(), and a call that meets a series whose loss is not placed (guard). After it, always: all that was received is parsed, a loss is placed (`fin` never while LOSS), kept and ended are final, every failure of the series of whatever kind says mayHaveRun true when kept != kept0 (`serOverKept`, a pass over `pend`, `failure`, the first failure and the late one; taken out it changes none of seriesexits, seriesdc, seriesen, seriesmc, seriesx, series, serieswk and k2, and seriesnu is red: its pipeline that fails with 40001 after a kept INSERT says mayHaveRun false), the statements are freed, a connection that is dead is settled and `open` cleared |
| **failure landed / seen** (`pend`, `failure`, `seen`) | an ErrorResponse parsed; a loss | err() (seen); the next call that starts something forgets a seen one | not seen: an unseen failure blocks every call that starts something; finish() with an unseen failure of the series leads the rest out first, then answers false | the failure stays | `land`, `fail`, `blocked`, `serFinish` |
| **inside is unknown** (`ser.unsure`) | an ErrorResponse of a COMMIT-like statement | the next ReadyForQuery (it sets `inTx` from its status and counts `ended` if the block was open and the status is I) | outside, for a loss in between | true (kept) | `serLossKept`, the READY branches |
| **the BEGIN of begin() is in this flight** (`flightBegin`) | build() with `begun` set | the tag BEGIN of that flight (it worked), or the ReadyForQuery (it did not: an ErrorResponse was parsed (`srvErr`), the status is not T or E, and the tag BEGIN was NOT read; a COMMIT-like statement that failed is not the BEGIN) | not in the flight | the block stays failed on our side | `parse` |
| **the server has failed this batch or script** (`ser.srv`) | an ErrorResponse that is not a FATAL, parsed, whatever failure holds the place | a new series | not failed | `finish()` is true only without it (`seriesWell`) | `serParse` |
| **the statement answered with an error** (`ser.errAt`) | the ErrorResponse of statement i (not a FATAL) | the ReadyForQuery of statement i | none | the statement is "answered", not "left without an answer" | `serLossKept`, `serErrorAnswered` |
| **what the series owes** (`ser.said`, `ser.lateGiven`; `serOwes()`, `serLate()`) | `said`: the loss of the series became the failure of a call (`land` when the loss itself landed, `lose()` when nothing held the place); `lateGiven`: the server's error that waited in `lateErr` was handed out; both are set to true by an exit that the program chose (finish() false, rollback(), close(), the end of transaction()): that exit has spoken for the whole series | a series that is over (OVER, ENDED, GONE) with a loss that was not said (a statement's own failure, or an unseen failure of the program's, held the place), or with a `lateErr` that nobody got | the first STARTING call that comes after the series, before its claim ends and before a new series wipes the record (`serStart` asks first, `guard()` for everything else), and the exits; `nextResult()` at the end of the series gives `lateErr`. Not questions (ok, alive, status, err). It fails with the failure of the SERIES (mayHaveRun by kept != kept0), not with "the connection is closed" about the call alone; an unseen failure keeps the place and the debt waits behind it. A failure that was SEEN is never put back over what the end of a series has landed (`serEndTail`: only an unseen one is). A getter misfit that is only a counter is turned into the failure (`misfit()`) before a place copies `failure`. A handle whose copy took over says mayHaveRun true only when it had a flight or a series open at that moment (`current()`), else false |
| **a flight is open** (`open`) | a flight started | the ReadyForQuery, `endForGood`, the wall (`wallTurn`), `serEndTail` for a connection that is gone: **`open` is cleared by whatever ends the connection or the series that was on it** | closed | no loop waits for a flight that is not there | `endForGood` |
| **the connection is dead** (`dead`, with `h`) | `endForGood`, a FATAL, a client_encoding that is not UTF8, the wall | `settle` closes the handle (`h` = 0): **settle is called by every exit** (`serEnd`) | alive | alive is `aliveNow`: a handle, not dead, not lost | `aliveNow`, `settle` |
| **a piece waits** (`ser.restN`, with `pushed`) | `serQueue`: what the kernel took is out, the rest waits in `out` | the rest sent whole, or the connection closed (a Terminate is not written over a rest: no byte after a cut message) | nothing waits | nothing new is built while it waits | `serKick`, `shut` |

A failure of a call that comes after a series (the ROLLBACK that leads it out cannot be sent, the connection was already gone; close() in a transaction) says `mayHaveRun` true when that series kept anything
(`txRollback`, `shut`): the call's own statement kept nothing, but the failure is what the caller sees next to rows that are there.

Rules that follow: (1) `inside` is true only by evidence. (2) After an error of a statement that may end a block it is not known whether the block is still open until the ReadyForQuery says (`unsure`): nothing is taken as inside meanwhile. (3) A series that is over says the same thing at finish(), rollback(), the end of transaction(),
close() and a later call. (4) What a COMMIT, ROLLBACK, ABORT and PREPARE TRANSACTION answer in and outside a block, in the simple and the extended protocol, is `tests/tagtable/tags.pl`, run by hand against PostgreSQL 17.

Two more rows. **The loss placed** (phase LOSS): the connection was lost and the loss is not placed yet (bytes that had come must be parsed first, then the loss is placed, counted and reported). Set by `lose()` when
unread bytes are there; left by `serLossPlace`, which the parser calls where it finds no further whole message and where a message ends the connection (a refused message, a FATAL, a client_encoding that is not UTF8: `lossEnded`); no loop may turn on LOSS without consuming a message or leaving it. **A series becomes over only when its loss is placed**: the phase is never OVER while it is LOSS, and `serSetOver` reads
what is in the buffer first. **No empty failure**: no public call returns false with an empty `err()`, except nextResult()/next() at the end of the results and transaction() whose block returned false by itself; the
tests assert it after every call (serieskept: the ways out; the random tests).


**Structure.** (1) `Ser.phase` is one value (not five Bools); a combination that means nothing cannot be written. (2) The facts that decisions read are fields set where the message is parsed,
not read back from the report: `ser.srv` (the server has failed this batch or script), `ser.errAt` (the statement whose ErrorResponse was read and whose ReadyForQuery was not), `Core.srvErr` (an ErrorResponse was parsed in
this flight: the cache repeat, the BEGIN that failed), `inTx`; nothing that sends, skips, folds or ends a series reads `pend` or `failure`. What still reads the reports, and why: the storage of the first failure (`if pend is
empty then pend = e`, in every branch that parses an ErrorResponse or a failure of ours), landing (`land`, `fail`, `blocked`, `errNow`, `serNote`, `serFixKept`: they ARE the reports), the choice in `lose()` between landing a
report that is there and reporting the loss, and `noteLost`/`noteEnd` of the single flight, which fold by the `mayHaveRun` that the parser put into the report (a fact computed at the parse; the series folds by its own facts).
(3) **Alive is one function over the facts**, `aliveNow`: a handle, not dead, not lost (a loss that is not placed is a loss); `alive()`, `status()`, `rollback()`, `transaction()` and `guard()` use it; nobody asks `h` alone.
(4) **The wall of the loops**: every loop that parses goes through `Core.parse`, and every turn that waits goes through `pause`; `ticks` counts the work (bytes parsed, received or sent, a wait) and `idle` the turns without any (`madeProgress`, rules.clvr, with laws); NO_PROGRESS_MAX (100,000) such turns in a row end the call with Protocol "internal: no progress", close the connection and place a loss that was not placed. The loops and their
walls: parse0, serParse, drain, step, singleRead, serPeek, serStep, serDropRows, serToReady, serSetOver, serEndNoIo (all through parse, so the wall of parse; serSetOver and serEndNoIo also stop when a turn parses nothing);
fill, event, sendOut, pause (the clock and the limit of the call, and `ticks`); serKick and serPiece (each turn sends a byte or builds a statement: bounded by the statements); serTop (64 turns); lose (64 reads); the login
(`event`: the limit of the login).
   A wait counts as work only when the clock moved by a millisecond or more across `net.wait`: a wait that returns at once and brings no byte is no progress (bytes are counted by the receive and the send). If every return of `net.wait` counted, a loop that spun through immediate returns (a level-triggered readiness with nothing to read) would never reach the wall; only the time limit would end it, and with `NO_LIMIT` nothing would.
(5) Also in their rows and tests: fill() waits in both directions while something is to be built (serieshg, seriesclose kind 8); no byte after a cut message (seriesclose); `inside` and `ended` only from answers (seriespb, seriesmc, serieskept); the tag ROLLBACK outside a block (seriesmc, tests/tagtable).


## Batches, pipelines and scripts: the rules


`queries()` and `q.add(sql, params)` make a list; `db.batch(net, clock, q)`, `db.pipeline(net, clock, q)` and `db.script(net, clock, sql)` send it. A `true` return says the first
piece went out, nothing more. Then `nextResult()` (true while there is a result), `next()` and the getters, `skip()` or `endResult()` (reads and drops the rest of the result;
true when its statement worked), and `finish()` (reads all that is left; true when every statement worked). `err().query` is the place of the statement, from 0. Until all is read no
other call that starts something runs: it is `Busy`; `close()` before that says so (`State`) and closes.

- **batch**: one Sync at the end. Outside a transaction it is one implicit transaction: the **first failure of the server skips all the rest** and the server undoes what came before it
  (unless a statement of the batch ended the transaction itself: COMMIT, a CALL that commits, CREATE INDEX CONCURRENTLY, which the server refuses in a batch). Inside `transaction()`
  or after `begin()` the batch runs in that transaction. A Flush follows each piece, so that the answers come while the rest goes out; it does not change the transaction.
- **pipeline**: a Sync for each statement; each fails alone and the others go on. **In an open transaction a failure aborts the transaction and every later statement fails
  with 25P02**, each at its own place: it is not hidden. A pipeline outside a transaction commits each statement by itself.
- **script**: the simple protocol, several statements in one text, **no parameters**, one result for each statement. **Its rows are text**: read them with `text()` or `bytes()`
  (the numeric getters say `Decode`). It is one implicit transaction, unless the text ends it. A script that does not parse says `mayHaveRun` true (a CALL that commits and then fails
  looks the same). A COPY in a script ends the connection with `Protocol`. Savepoints belong in a batch or in single statements inside `transaction()`: a script's tag ROLLBACK is the
  same for ROLLBACK and ROLLBACK TO, so any ROLLBACK in a script ends the block's transaction as far as the tag tells (transaction() does not commit); what was kept is then decided by the status of the last ReadyForQuery (T: the block was still open, nothing of the script was committed).
- **A failure that only the client sees** (a float that the server took for text, a COMMIT answered with the tag ROLLBACK) stops nothing: all of the batch is sent, the failure is reported at
  its place (`mayHaveRun` true when it may have run; a COMMIT answered ROLLBACK inside a block that had failed kept nothing: false), and the other statements have their real results. When a later statement fails on the server the whole batch is undone, although the earlier failure said
  `mayHaveRun` true (the safe side).
- **One function ends a series.** finish() with any unseen failure (the server's, a refused call, a getter), rollback(), the end of transaction(), close() and a call that meets a series whose loss is not placed all end it first:
  all that was received is parsed, a loss is placed, `kept` is final, every failure of the series says `mayHaveRun` true when anything of it was kept, the statements are freed, a connection that is gone is closed (`alive()` is
  false, `rollback()` is false with a reason, never with an empty `err()`). close() neither reads nor sends. **A batch or script is "well" (finish() true) only with every CommandComplete, the last ReadyForQuery AND no
  ErrorResponse for the series**: an ErrorResponse is never dropped, when a failure of the client's (a float taken for text) holds the place for the same statement the server's error is reported with the client's hint, else it comes
  at the next failure, at the latest at finish(). No loop turns for ever: a turn without a byte, a wait or a send ends the call with `Protocol` ("internal: no progress") and closes the connection.
- **A series that is over speaks for the whole series.** It is over when it was read to its end, led out (finish(), rollback(), the end of transaction(), a later call that meets its failure), closed (close()) or lost; at that
  moment a failure of the server that nobody had passed on has `mayHaveRun` true when anything of the series was kept, so `isRetryable()` is false and finish(), rollback(), close() and the end of transaction() agree.
  While it goes on, the failure of a pipeline statement speaks for that statement. finish() with an unseen failure of the series leads the rest out first and then answers false; it never returns with statements unanswered.
  No call returns false with an empty `err()`, except nextResult()/next() at the end of the results and transaction() whose block returned false itself.
- **A failure of rollback() or close() after a series** (the connection was already gone, it was lost while the ROLLBACK went out) has `mayHaveRun` true when the series before it kept anything; false only when nothing of it was kept.
- **begin() in front of a pipeline costs one round trip more; in front of a batch it does not.** BEGIN goes out alone before a pipeline or a script and is answered first; if it fails nothing of the series is sent
  (mayHaveRun false). A batch carries the BEGIN in its flight under its one Sync, so a failed BEGIN skips all of it; so do a single exec(), query() and the others. A `BEGIN` written as a statement of a
  pipeline does not protect the statements behind it when it fails. **When the BEGIN of begin() or transaction() failed, the block stays failed on our side**: `status()` is Failed, every call that starts something
  is refused with State and mayHaveRun false, nothing is sent, until rollback() (true) or commit() (false, as for a failed transaction).
- **What the server really answers** (PostgreSQL 17, `tests/tagtable/tags.pl`; `INSERT; X`): in the simple protocol and in a batch outside a block COMMIT keeps the INSERT, ROLLBACK and ABORT undo it (the tag is
  ROLLBACK, with the warning "no transaction in progress"), PREPARE TRANSACTION holds it in a prepared transaction in the simple protocol, **but a batch answers PREPARE TRANSACTION with the tag ROLLBACK and
  commits the INSERT**; in a pipeline each statement has its own Sync, so everything outside a block is committed one by one. So the tag ROLLBACK for a COMMIT or PREPARE is the evidence of a rollback only when a block was
  open. A block has ended when its end was seen in either way (the tag, or a ReadyForQuery that says outside while a block was open), counted once; an error of a COMMIT-like statement is no evidence (`COMMIT foo`, `ROLLBACK foo` and `COMMIT PREPARED` fail and leave the block open, failed).
- **mayHaveRun is false only with positive evidence that nothing was kept**, by one rule (`keptAfter` in rules.clvr, proven where it is pure) over the facts of each statement (its class, whether a
  transaction was open, and whether it worked, failed, or left without an answer): nothing of an Execute (or of the script) has left; or the server answered every statement that left and each is an error,
  or ran inside a transaction that was undone or is still open (a lost connection undoes it); or a batch or script whose implicit transaction the server failed, with no COMMIT-like end before. Everything
  else is true. **True although nothing was kept** (the library cannot tell, and says so): a statement of a pipeline outside a transaction that worked or left (it commits by itself, a SELECT included);
  a batch or script that ended idle having done anything in its implicit transaction; any COMMIT, END or PREPARE TRANSACTION that worked or left; a statement that is not plain (CALL, DO ..) outside a
  transaction, also when it failed; a script that failed, or was lost after a byte of it had left. **Once the series is over (read to its end, finish(), rollback(), the end of transaction(), close(), a loss) the failure speaks for the whole series**: `mayHaveRun` is true when anything of it was kept,
  so `isRetryable()` is false and nobody runs a half-done pipeline again; per result (`nextResult`, `endResult`) a pipeline's statement speaks for itself, a batch's or script's for the whole.
  What a function does outside the transaction (dblink, a sequence) the library cannot know. A COPY to a file or a program is kept, inside a transaction too (see "COPY TO STDOUT").
- **Transactions**: a batch, pipeline or script inside `transaction()` or after `begin()` follows the state statement by statement (BEGIN, COMMIT, ROLLBACK, AND CHAIN, SAVEPOINT in
  its SQL); a COMMIT or ROLLBACK in it ends the block's transaction, so `transaction()` does not commit and says `mayHaveRun` true when something was kept. `rollback()` and
  `transaction()` first lead an open series out: nothing more is sent, a batch gets its Sync only when every statement has left or the state says "inside a transaction"; else the
  connection is closed without it (`rollback()` is then false with `Closed` and says why in `err()`: no call returns false with an empty `err()`, except nextResult()/next() at the end of the results and transaction() whose block returned false itself).
- **Memory and size**: the statements are kept compactly (a few bytes each besides their SQL and values) and sent in pieces of about 32 KB, at most 1,016 statements without an answer (the window; `tests/seriessmall.sh` runs the cutting and walking suites with a window of 56); a statement larger than a
  piece is a piece of its own. **A send of a series never waits and never reads**: what the kernel takes goes, the rest of the piece waits with its offset, and the calls that read send more when the socket is
  writable (and give up on the same time limit). So a hundred thousand statements fit a small heap, and the receive buffer holds one message in the making and one receive however the answers add up:
  `maxMessage` is a limit on one message, never on what several statements answer together, and no connection is lost through the size of answers that the program has not read yet. `batch()`, `pipeline()` and
  `script()` may return `true` with a rest waiting; its loss shows at the result it concerns. A statement of 20 MB in the middle of a pipeline is one piece that goes out as the socket takes it.
- **The time limit** counts for the whole series, as for a query (`setTimeout`, `timeoutOnce`): set it for the longest batch you send, not for one statement.
- **`timeoutOnce()` and `uncached()` are for the next call that starts something, and are used up by it, whatever comes of it** (it started, it was refused, it failed, `Busy`, an unseen failure): a setting never
  reaches a later, unrelated call. **`affected()` is 0 after any call that returned false**, `finish()` included; after `finish()` true it stays the count of the last result.
- **The cache** (`statementCache`): a series uses entries that exist (a hit) and makes none; `uncached()` before a series holds for all of it and is used up by it. After a 0A000 or 26000 every
  statement of the window on the same entry fails too, each at its place.
- **A connection lost**: what had come is read first (results are given, a FATAL's own reason is reported); the failure is at the place of the first statement without an answer. **Good means
  evidence that the end was read**:

  | | a result is good when | the whole is good when |
  |---|---|---|
  | pipeline | the statement's own ReadyForQuery was read (a deferred trigger can still fail after the tag) | the last ReadyForQuery was read |
  | batch | its CommandComplete was read: "worked, not yet committed"; the last result only with the ReadyForQuery | the ReadyForQuery of the Sync was read |
  | script | its CommandComplete was read, the same meaning | the ReadyForQuery was read |

  A result that was cut in the middle of its rows is a failure at its `endResult()` or `skip()`, never `true`. `nextResult()` is false with `ok()` true, and `finish()` is true, only when the
  last ReadyForQuery was read; otherwise they say the loss, every time. `finish()` of a batch or a script that the server failed says false, also when the failure was seen. `rollback()` and the end of
  `transaction()` **end** an open series, for all three kinds alike: after that `nextResult()`, `endResult()` and `finish()` are false with `State` every time, until a new series starts, and
  `mayHaveRun` is true when anything of it was kept or may have been.

  **Which series the calls speak for**: `nextResult()`, `endResult()` and `finish()` never speak for a series that is not the last thing the program started. A start that is refused while a series is open
  is `Busy` and the open one stays (`finish()` leads it out). A start that is refused or fails for any other reason (an unseen older failure, a closed connection, no statements, a zero byte, too many
  parameters, a session that is gone) leaves a series that did not start: the three are false every time with the start's own failure. Any other call that starts something (`query`, `exec`, `prepare`,
  `begin`, `commit`, `transaction`, ..), and the end of `transaction()`, ends the claim of the last series: the three are false with `State` afterwards, `mayHaveRun` as it stood for that series.
  `finish()` twice in a row with nothing between stays true.


## The check of the described type of a parameter (parameters sent as text with their type open)

A value whose meaning changes with the type of its place goes as text with its type left open, and the type that the server describes for the parameter is
checked: `Params` keeps a kind for each parameter (`CK_*` in params.clvr; `checkFits` in rules.clvr is the rule, `untypedText` in error.clvr the message). The kinds:
a float (a number type: float4, float8, numeric and the whole numbers; the bytes sent are those of the first build, `tests/bytes` compares them with a reference
build), a timestamp (only `timestamp`), a timestamptz (only `timestamptz`; never the other, never a date, a time or text) and a list of text (an array type: a
built-in one by its number, `builtinArray`, whose list `tests/typespar` compares with `pg_type`; a type made in the database, oid 16384 on, is let through, as the
client does not know it). Anything else is `Fail.Untyped`, naming the type found and the cast. The check is made where the description arrives: before the statement is
sent on a hit of the statement cache (`mayHaveRun` false; what does not fit the entry is first asked of the server, "Asked for its place"), at the ParameterDescription on a miss (the statement has run when the program hears of it:
`mayHaveRun` true; in a block nothing is committed), and in a batch or pipeline at the statement's own place. `tests/typespar` runs each case in all those ways in a
session whose time zone is not UTC (under UTC the mistakes of a timestamp parameter are invisible) and looks at what the table holds.

## Lists (arrays.clvr)

The binary form of an array is read by one head reader (`arrHead`: number of dimensions, flags, element oid, count and lower bound; `arrEl`: one element) that the three getters share. Only the
empty list (no dimension) and one dimension with the lower bound 1 are read. The flags word is 0 or 1 and nothing else (the server sends 1 for a list that has no NULL after an UPDATE of an element, so
the flag is not a promise); the element oid must be the one of the column's type; the count is checked against `(bytes - 20) / 4` (each element has at least its length word) before anything is
allocated, which bounds the work by the message and not by the number in it; every element's length is checked against what is left, the elements of a whole number against 2, 4 or 8 bytes by the
element type, a uuid against 16; bytes after the last element are refused. Memory is by the elements (see README, Lists). A text list as a parameter goes as the array literal with every element in
double quotes and only the backslash and the double quote escaped (100,000 random strings over the characters that matter came back unchanged in the test that found the rule); a zero byte in an
element makes the parameter one that cannot be sent (`addBad`: the kind `CK_BAD`, with the reason as its bytes), which `build` (and the series start) refuses as `Fail.Config` before anything is sent, with the number of the parameter. The three list parameters differ in their type: whole numbers and uuids are
declared `int8[]` and `uuid[]` (the server compares `int4 = ANY(int8[])` and inserts into `int4[]` from it), text is open and checked (kind `CK_LIST`).

## A value inside a value (`list`, `inside`, `dims`: row.clvr, arrays.clvr)

The parts of a value are columns of a small `Row` of their own, so that every getter there is reads them, with its rules and its texts, and no getter exists twice. `list` moves one element at a time under column 0;
`inside` puts all fields of a record, or all elements of a list, side by side.

**The buffer is lent.** The part row takes the receive buffer from its row (`rowTakeBuf`) while the block runs and gives it back after (`listClose`, `partsClose`), so nothing is copied and nothing outside it can be read by accident:
the spans are made from checked lengths only. The compiler keeps the outer row out of the block, for it is passed as `&mut`. A line of a list with more dimensions is copied, since it needs a head of its own (one dimension less, the same
element oid, the remaining dimensions with their bounds); so the inner `list` or `inside` is the outer one again, and a lower bound is checked at each depth by the one rule. A part that a program keeps (`e.share()`) shares the buffer, which is copied
when the connection writes to it next.

**What is checked before anything is made** (`listHead`, `fieldsFit`): flags 0 or 1, the oid of the elements that the list's type has, 6 dimensions at most, each count against the bytes with the product of the counts before it (`countFits`; both factors are
under 2^31), the lower bound with its count (`boundFits`, the server's own rule), the number of fields against 8 bytes for each. Then each length against what is left (`partFits`), and no byte may follow the last part. The laws of `src/laws.clvr` hold these rules
for all numbers.

**A misfit** stays with the part row as its reason, and `taken` carries it up, once per level and with the place in front; the counter of the misfits is shared, so the connection knows of it at once, also for a part that was kept. The walk of `list` ends
with the first misfit, and its `Buf` is empty then.

**Types.** The elements of a built-in list are looked up in a sorted table of the 82 that `pg_type` has below 10,000 (`builtinPart`; `tests/listbytes` compares it and the two small tables of the ranges, `builtinBound` and `builtinSpan`, with the server, both ways). The server describes a column whose type is a
domain by what the domain is over, but names the domain inside a value; `readAs` therefore does the same for a learned domain that is not over text.

**The type parameter is called `PgT`.** A program that has a type of its own named like a type parameter of a library does not compile (0.4.3: ``type parameter `T` of `pgclient::Row$list` would hide the record `T` ``), so the usual
`T` would refuse every program that has a `T`; `tests/live` is one.

**The oid 705** (`unknown`) is that of a literal without a type inside a record, `ROW('a', 1)`; its binary form is the text, so `text()` reads it. A column never has it: the server makes it a `text`.

**A failure text names SQL that keeps the value.** Two rare cases are left: `::timestamptz` of a text without a zone takes the zone of the session, and `::text::numeric` of a float needs `extra_float_digits` at 1 or more, which is the default. A slice with numbers drops elements (`('[0:2]={1,2,3}'::int8[])[1:3]` is `{2,3}`), so the text for another lower bound says `c[:]`, which keeps all and counts from 1 in every dimension. The same holds for the texts of the other getters: a
timestamptz for `date()`, `timestamp()` or `time()`, and a timestamp or a date for `timestamptz()`, name `(c) AT TIME ZONE 'UTC'`, since the bare cast goes by the zone of the session (with the brackets, since AT TIME ZONE binds closer than `+`); a float for `numeric()` names `::text::numeric`, since `::numeric` keeps 15 digits (6 of a `real`); `int8Array()` says that `::int8[]` rounds. `tests/lists`
(`advice`) takes each text, runs the SQL that it names in a session that is not in UTC, reads it by the call that it names and compares the whole value.

**The evidence.** `tests/lists` compares with the same values as rows of their own. `tests/listbytes` changes the bytes of twenty values, eight of them ranges and multiranges (each byte in eleven ways, each word to fourteen numbers, cut at every place, longer, three words of the head at once) and
sends every one to the server as a parameter of the type. The client may be stricter for four reasons only: an oid that no built-in type has, which the server passes over; several dimensions of which one is empty; flags that no range has, which the server passes over too; a value of one element that its getter refuses anyway. It is laxer for ranges in one thing: it does not
know the order of the bounds, so a lower bound above the upper one, or a closed bound at the end of its type, is seen by the server only (22000, 22003, 22008), which never sends such a value.
The text getter takes a zero byte, which the server refuses in a text and never sends. Every value is read twice, between bytes 00 and between bytes ff, with the same result.

## Ranges (`range`, `rangeOrNull`: ranges.clvr, row.clvr, rows.clvr)

**The value.** `PgRange<PgT>` has nullable bounds. `pgRange` takes them nullable too, though `pgRange(1i64, 5i64)` then needs its type in the brackets: with parameters of the type `PgT` a `pgRange(from, to)` of two `I64?` would compile into a range of `I64?`, whose missing bound is a value and not "no bound", without a word. An infinite date is a value. An empty range with a bound can be made by
the constructor, so it is looked at when it is sent (`Config`).

**Reading.** `rangeHead` reads one byte of flags and the bounds. Refused is what no server sends: a flag beside the five, "empty" with any other or with bytes behind it, a side that has no bound and to which it belongs (`rangeFlags`, with laws), a bound that is cut or of the length -1, bytes behind the last one. The server's own receive function masks the unknown flags, the client does not: what it does not
understand it does not read. The bound is column 0 of a row of one column that has the buffer meanwhile, as in `list`. A multirange is walked by `list`: a count, then length and bytes of each range, no head, no dimensions, no NULL (`Walk.spans`).

**D3, one call for one shape.** `list` takes a list or a multirange, `range` a range, `inside` a record or a list; every other shape is a misfit that names the right call, a getter of one value too, and a NULL of the wrong shape is no NULL of the right one.

**Sending.** A range is held (`PART_RANGE`, above) and always asks for its place, also when the bounds have a declared type: `int8` bounds are those of an `int8range`, but the same bounds go into a domain over it or a range type of the database, and nothing in the bytes says which. For the same reason **the second Parse declares the described type of every range and multirange, the built-in ones too**.
A list names the type of its elements in its head and the server compares it, so a built-in list stays open there; a range names nothing. Left open, the bytes of a `tsrange` would be read as a `tstzrange` when the place changes between the flights, without an error. Declared, they are 42804 against another range, a multirange, `jsonb`, and 42883 for a function that takes another type.
A list of ranges has the oid of the range type in its head and stays under the rule for lists. `tests/ranges change` has the ALTER earlier in the same batch, a statement of the cache behind an ALTER of another session, and a function that is replaced between the flights, for a `tsrange`, a `tsmultirange` and an `int8range`, whose bytes the other type would take or not. `pooled` sends the values of both types through PgBouncer while the column goes there and back, so that the pooler has statements for the one text from both times. Neither the repeat of "42804 at the Bind" nor the declared type is needed for that alone: each can be taken out and no call goes wrong, so neither has a plant there.

**One change is no error**: a column that became `text` or `varchar`. The declared range goes there by the server's assignment cast, as a declared `int8` does. It is the server's conversion and not ours: `SET DateStyle = 'SQL, DMY'` or another `TimeZone` in the session gives `["01/01/2000 00:00:00 UTC",)` or `["2000-01-01 04:00:00+04",)`, byte for byte what `x::text` is in that session, and it reads back as the same range there. Too long
for a `varchar(n)` it is 22001, with nothing stored. A place that is `text` when it is described is refused by the client.

**What a bound may be** is the rule of an element (`sortFits`, on `colTakes`): the sort of the bounds must be what the subtype takes. Whole numbers are not converted, but for bounds that are `int2` or `oid` ("int2 and oid", below): `int8` for an `int4range` is refused and `int4()` named. In a typed row they are written in the width of the column, as elements are there. That difference is the one of lists and single values. A kind has one bit each for list, range and multirange
(`KC_LIST`, `KC_RANGE`, `KC_SPANS`) beside the kind of the bounds, so `placeKind` is one function for parameters and COPY, for all shapes. Not written: a range over a list or a range, or over a text type with an input function of its own; and a list of multiranges, whose inner form is that of a list of lines of ranges, which must have one length. The texts name the way as text, and `tests/ranges` goes it.

**A NULL range and a NULL multirange go to every range and every multirange**, whatever the bounds are, through domains as well, as a NULL list goes to every list: there is no value that could be misread. Only a value must have the shape of its place. A NULL range is refused for a list of ranges, with `list()` named. In a typed row the column is known before, and a null follows the rules of a value there, as the null of a list does: the call must fit the column.

**A multirange as a parameter** is a list whose place is one. The head goes, the count stays (`spansInto`); refused are elements that are no ranges, a NULL, lines, a first index. In a typed row the place is known before, and `draftSpans` writes the form at once.

## A list as a parameter (`list`, `listOrNull`, `listFrom`: lists.clvr)

**Why the element is nullable.** Only the block knows the type of the elements, and for an empty or a NULL list there is no element to call it with. If the type went open then, a statement would work in every test that has elements and fail, or
mean something else, with the first empty list. Run on PostgreSQL 17 with `'{}'`:

| the statement | the type open | declared `date[]` |
|---|---|---|
| `cardinality($1) = 0 OR d = ANY($1)` | 42804 | works |
| `$1 IS NULL OR d = ANY($1)` | 42P08 | works |
| `SELECT count(*) FROM unnest($1)` | 42725 | works |
| `array_length($1, 1) IS NULL` | 42804 | works |
| `f($1)`, with `f(text)` beside `f(date[])` | takes `f(text)`, without an error | takes `f(date[])` |

So the block is called with null first, once for each list and at each depth, and only the type of what it returns is looked at. It is called so beside elements too, though they would tell the type: a block such as `if (x == null) { p.int4(null) } else { p.int8(x) }` would otherwise send another
type for an empty list than for a full one, and a block that gives nothing for null would fail with the first empty list only, in production and not in the test. Each element must have the type that the block gave for null. A block that returns no value, two values or a value whose type goes open is refused
there with the same words as with an element. A NULL list of held elements does not say what they are; the first line does then, and an empty list of such lines has the sort 2277 for its elements, whose types come from the place. `tests/listsend` runs these and seven more statements with NULL and with 0, 1, 2 and 3 elements, against the same list written in the SQL.

**Declared, or asked for.** A list of the eight types that are declared goes in one flight with the type of the list declared, so it means what the single value means. For values that go open (text, floats, timestamps, intervals) the type of the place is asked for first: "Asked for its place", below.

**The rules** (`draftAdd`, one call for each element, and `draftValue` for what the rows of COPY share): exactly one value; one type for all; an element or a line, not both; each line with the dimensions, counts and first indexes of the first line; no line that is NULL; six dimensions; a first index that the server takes
with its count (`boundFits`, the rule of the reader); less than 1 GiB. The first reason is kept, with the line it came from, and the block is not called again after it; a number that is refused is named by its place, never by its text. A line comes as a finished list (from `list`, `int8Array` or `uuidArray`), and its elements are appended as they are, so more dimensions
need no rule of their own. A list of empty lines is `{}`, as in the server. A number goes as text by itself and in the server's binary form in a list, by the writer that the rows of COPY use.

**Cost** (one core, release build, instructions counted): about 660 for an element of `list` with `int8`, 34 for one of `int8Array`; the block fills the same `Params` again for each element. The call with null costs about 330 instructions for each list, and the comparison of the types 3 for each element (a plain query of one row: 8,130). A statement without a list costs what it did.

**The inner form of a value with parts.** Lists, composites and ranges whose types have to be asked for are held until they are known. Their form is one for all: a value is one part, that is its sort (4 bytes), its length (4 bytes, -1 for NULL) and its bytes. The sort is the
oid of the type that the program gave, and the bytes are the server's own binary form of that type, with parts inside for three sorts:

| sort | the bytes |
|---|---|
| 2277, a list | the form of an array: dimensions, flags, the sort of the elements, count and first index of each dimension, then length and bytes of each element |
| 2249, a composite | the form of a record: the number of fields, then each field as a part |
| 3831, a range | the sort of the bounds, one byte of flags as in the server's form, then length and bytes of each bound that is there |

So `listHead`, `arrEl` and `fieldsFit` read it, and a list whose elements have a declared type is the same bytes as the parameter that is sent. Whoever puts the oids of the place in stops at 64 levels. A held value has the kind `CK_LATE` (`addPart`) and, among the types, the number 1 (`TYPE_HELD`), which is no type of a parameter: it tells the
statement from the same one with an open `text()` in the key of the cache. `tests/listparts` makes such values (a list of composites with ranges, lists, and a composite inside), puts in the types with a stand-in for the question, written without the code of `deepInto`, and lets the server compare them with its own.

## Composites as parameters (records.clvr, typecheck.clvr)

**Writing.** `composite` gives one part of the sort 2249, whose parts are the fields (above). When the type of the place is known, `deepInto` writes the inner form for it: a stack of open values in place of recursion, so that no depth of a value is a depth of calls. Every field must fit its type as a single parameter must (`sortFits`), and the way to the
one that does not is put together from the inside out. A part is read only inside of the value around it, and a composite has as many as it says: what ends before its parts do is refused, and so is a parameter with parts that is no list, no range and no composite. No call of ours makes one; `tests/listparts` does. The number of the fields and their types come from the learned map (`Core.fields`). A field is sent under the oid of what its domains are over, and that of `text` for an enum or a text type (`sentAs`): the server compares it only where both are built in. That catches a field whose type became another
built-in one (42804), and nothing else; hence the two checks.

**Why two checks.** The server looks a composite's fields up when it takes a value apart, as often as it does so, and by the definition of that moment. The value names the oids of its fields, but one that is not built in is not compared: an `int8` whose field became a domain over `float8` is read as its bits, without an error. A check (1) between Bind and
Execute stops a type that was altered before anything ran; it does not see what happens while the statement runs. A check (2) behind the Execute, in front of the Sync, does, and the server takes the statement back with it. (2) alone would let a CALL commit and rows go out first. The two ask different things: (1) asks the session what the types are, and (2) asks the catalogue whether they were altered. The text of (1) asks for the type of each field as the server takes it now
(`pg_typeof`), and with `has_column_privilege`, which is NULL for a dropped column, whether it is the same column: a field that was dropped and made again under the same type is another one. The columns of a type are asked for in one `NOT EXISTS`: against a call for each, a check costs 5 µs more for one field, the same for three, 6 less for five, and about half from fifty on. Of the 61 µs that two checks with this text added to an `INSERT` for a type of five fields, 10 are for their messages with the least text there is, client and server together, and 2 of these for building the text, which is therefore not kept; the rest is the server's reading and planning. It is not a kept statement: that would be planned once and would not hear of the change.

**What (2) asks** (`pairLast`). It had the text of (1) once, and that was not enough: what the session has heard of by now says nothing of the moment in which the value was read. A type that is altered in place and altered back while a statement is planned was seen as unaltered by both (`tests/compsend`, part `storm`: some of a hundred flights stored the bits of a float). But every ALTER of a field, also one that takes another back, writes a new version of its row in `pg_attribute`, and the number of the transaction that wrote it is its `xmin`.
So `learnTypes()` brings `xmin` with each field, and when the learned versions are the last ones at the end, no other transaction has altered a field since, whenever the server read the value. For all types together, in one pass over their rows, each row by itself:
- What the field is of, its number, its type and its `xmin` are together those of one learned field: one text for each row (`concat_ws`), looked up in the list of the learned ones. For a change by another transaction `xmin` alone would do. The session's own open transaction writes everything under one number, and there the other three count: when it has made two types and learned them, and a statement gives a field of one the type that the same field of the other has, a comparison with three lists would find each part in its list.
- `currtid2()` gives the place of the row itself: no later version is committed. A transaction of REPEATABLE READ sees the old version for ever, and `currtid2()` looks with a snapshot of its own.
- `has_column_privilege()` is not NULL: the field is not gone. Of a row whose later versions are gone too, altered, altered back and dropped, `currtid2()` gives the place that it was given. The CASE keeps the order, since `currtid2()` opens the catalogue by its name, where the session hears of the DROP, and the other goes by what the session knows.
- All rows of the types are counted, those of dropped fields too, against the sum of the numbers that were learned (`relnatts`). A row of a dropped field stays, so the number falls only with DROP TYPE, which takes all rows of the type, and then its fields are missing among the learned ones; one more is a field that was added. An old snapshot does not show that one.

Against the text of (1) in its place it costs 11 µs more for a type of five fields, and a batch and a list, where one is for many values, cost the same as before. It takes no lock on a type, so it does not wait for an open ALTER. It is refused for a change without an effect: RENAME ATTRIBUTE, the same type, another COLLATE. VACUUM in all its forms, REINDEX, a new name or owner of the type, a table with the type and a lock on the row leave the version as it is. Run: more than 100,000 cases of changes at every pair of places in the flight (single calls, batches, pipelines; lists, ranges, domains, nested; four levels of isolation; direct and behind both versions of PgBouncer) without a wrong value, where the former (2) had 105 in 5,771.
What it cannot see: a transaction makes or alters a type and learns it, and then a statement in it alters the type of its own parameter while it runs, and takes that back. All versions have the number of that transaction, and the last one looks like the learned one. (The text of (1) in its place did not see it either.) No wrong value is known from it: a value that is read behind a change by its own session is refused by the server itself (22P07 for the whole value as text, 42804 or 22P07 for a field). In a block with EXCEPTION, or behind a savepoint set after `learnTypes()`, the number is another one, and the change is found. Also: after a failover that lost the last transactions the new primary gives their numbers out again, and a field that was altered there under the very number that was learned, to the same type, counts as the learned one (the types of the fields are compared all the same, so one with another type is found). And a commit is visible to others a moment before its messages to the sessions are sent (`CommitTransaction` in xact.c: `ProcArrayEndTransaction`, then `AtEOXact_Inval`); in that moment a session can read by the old definition what it takes for the new one. No run has shown it.

**Why `currtid2()`, and what else there is.** It is a function for the ODBC driver, without a line in the manual; it is in the source of 13, 18 and the development branch, and its sister `currtid()` was removed in 14. The documented way is `xmax`: a row has a later version when `pg_xact_status(xmax)` is `committed`. It was run beside the other and found every change, also the DROP. But a mere lock on the row sets `xmax` too: after a superuser's `SELECT .. FOR SHARE` on `pg_attribute` every statement with the type is refused, `learnTypes()` does not cure it, and only VACUUM FREEZE does.
It does not make the session hear of anything either, so `learnTypes()` would need another way to do that. If the function goes one day, that is the one to take, with the words "a lock on the catalogue" in the error. A server without the function, or a role without the right to it, loses only the sending (`Chk.blind`): a check that cannot be run is none. When the right goes while a connection stands that has learned with it, the check fails with 42501: the statement is taken back, the pool is told as for an altered type (`Chk.failed`), and what learns again finds no right and sends no composite from then on.

**`learnTypes()` must not know more than its session** (`learnText`). In an open transaction the answer can show a change of which the session has not been told, because it was committed between the Parse and the run of the question. The session reads the next value by the old fields then, and both checks find everything as it was learned. So the question itself calls `currtid2()` for each field in its select list: behind its snapshot, and the session hears there. It is never a kept statement, so that its Parse hears as well.
The error of a missing function or right comes in the question itself, and it is asked again without the call (`Core.learn`); in a transaction, where that error fails the block, the small question `CAN_HEAR` goes first, unless `Chk.hears` says that the connection has done it before; a call that fails takes that back (`Core.unlearn`), so that the next one in a transaction asks again. A pool keeps both marks with the types.

**No name** (`TYPE_FIELDS`, `carriesFields`). The checks see the type and not the statement. A statement that the server has kept goes by the number of a field: of `($1::p).a`, kept before `a` was dropped and made again, it gives NULL without an error, with a value that is right and two checks that pass. So a statement with a composite in its values, at any depth, also a NULL one or an
empty list of them, never has a name: its held value has a type of its own in the key, and `build` gives no name for such a key, so no call, batch, pipeline or `queryPrepared` can hit one. Its Parse is in the flight of its checks each time. Behind PgBouncer a name of ours would also be kept by the pooler itself, under the text and for every client, where no client can make it forget.

**An entry without a name** (`askKeep`, `Cache.insertTypes`, mode 4). What the question brought is kept, at the second use as for every entry, at once by `prepare()`: the types of the places, and nothing at the server, so such an entry owes no Close. A use that finds it writes the values by these types and sends Parse, Bind and the rest in one flight, with no question; a batch or a pipeline uses it too and makes none, as with the others.
**The types of the held values are declared there, always**, also of a built-in list beside the composite, which stays open behind a question. Left open, the bytes would be read as whatever the column is by now, and a `bytea`, a `uuid`, a `timetz` or an `interval` can take them (run on 17.12: `tests/compsend`, part `known`). Declared, the server's own casts decide: 42804 at the Parse for every other type; a cast of the program's own that is `AS ASSIGNMENT`, which is its business; and its assignment cast to a string type.
This is the one change that is no error, the same as for a declared range ("One change is no error" under "Ranges"): the column is `text` by now and holds the text that the server makes of the value, as `INSERT .. SELECT` would write it. A first use, which asks, refuses it.
An error at the Parse or Bind drops the entry, and the call is repeated once with the question by the rule for a kept statement (`tryRepeat`: nothing has run, no transaction, time left), here for every error and not 0A000 and 26000 alone, since the answer of the server to the question is the better one. In a series the entry goes (`serTypesGo`) and the next use asks. What goes open without being held (a timestamp, a float beside the composite) is looked at behind the flight, as in every statement that has no entry.

**DISCARD PLANS** (`Core.replan`). What the session itself has kept goes by the same numbers: other kept statements, and those of PL/pgSQL functions, where the cache of the client has no part. So `learnTypes()` compares the fields of each composite that it knew with what it finds (`rowDiffers`: the oid in `pg_class`, the number of its rows, and the type, number and version of each field) and sends DISCARD PLANS when one differs, or when a composite is there that was not known to the call before, behind its question and inside its time. Nobody can say of such a type what its fields were when the session planned with it.
That is asked only where the session can have planned something: this connection has sent a statement, or it rested in a pool without a reset (`chk.old`: by `PgReset.Never`, or since nothing was sent in that loan), or there is a pooler (`chkPooled`, by what this very question has found, or by the option `behindPooler()`), whose server connection others have used. So a new direct connection is spared the round trip, and a new one behind a pooler pays it when the database has composites: a NULL that nobody hears of is worse. Behind a pooler in transaction mode the question and DISCARD PLANS are two flights. They reach one server connection, as a rule the one that answered, and the others keep their plans.
When the old fields were lost (a `learnTypes()` that failed, a check behind a pooler that did) no composite is known, so each one that is there counts. The reset of a pool does the same as DISCARD PLANS, so behind it nothing is sent on a direct connection. When DISCARD PLANS fails the call has failed, nothing is known, and the next one sends it. It drops no name, so the entries stay; it counts for nothing in `mayHaveRun`. It is not sent where nothing
differs, since it makes the session plan everything anew. Run on 17.12: an ALTER TYPE or ALTER TABLE alone leaves the plans as they are, since a plan does not note the types of its rows; a CREATE SCHEMA and DROP SCHEMA in the same transaction make every session plan anew, and so does a TRUNCATE of a table for the plans that name it. So a test that empties its table with TRUNCATE, or works in a schema of its own, does not see the fault.

**How many types** (`PAIRS_MAX`). The text of (1) is one join of a sub-select for each type, and the server's planner takes time and memory by the square of their number. The peak of the session, 17.12: 18 MB for one type, 51 for 100, 136 for 200, 462 for 400, 1,347 for 700, 2,685 for 1,000, which ended the server's process once in a container of 4 GB. So a statement takes 200, and more are refused when the types of the places are known, before anything is sent. (2) is one scan with one list: 1.2 ms and 18 MB for 200 types, where the former text took 36 ms and 224 MB. So a batch, whose (2) speaks for many statements, has no limit of its own.
Two texts with a sub-select for each type that is planned by itself grow nearly in a straight line (165 MB for 1,000) and cost the case that everybody has more, in every statement and twice: an `EXISTS` for each, 55 µs against 51 for one type of five fields and 101 against 93 for three; a `count()` of the privileges, 55 and 104. The check of the types behind a pooler has an `EXISTS` for each already: 38 MB for 100 composites, 235 for 1,000.

**On the wire**: Parse, Bind, Describe, (1) as Parse, Bind, Execute and Close on a portal with a name of its own, Execute, (2) as Parse, Bind and Execute, Sync. These are 12 messages with an answer, as many as clever-pgwire takes in one request; what stands in front (owed Closes, BEGIN, the check of the types behind a pooler) is a request of its own.
`tests/compgate/wire.expect` holds the messages of each way.

**A series** (`pairPlan`). Each statement has its (1) for its own values. (2) speaks for all values since the last (2) and stands where nothing may go on without it: in a pipeline behind each statement, since each has its Sync; in a batch at its end, in front of a statement that is not plain, and behind such a one that has a value itself. One at the end alone does not
hold: a COMMIT or a CALL in between makes what is wrong permanent (run on the wire: a batch [INSERT, CALL that commits] stored the wrong value, and with the check in front of the CALL nothing). What stays open is a CALL of its own: between (1) and its Execute, and while it runs, the type can change, and what it commits then nobody can take back. The call fails, and says that something may have run.

**What they say** (`pairError`). A server's error counts as "altered" by a list of what alterations were seen to give in that place: 22012 (another type, or another column), 42P10 (fewer fields than the text names), XX000 "cache lookup failed for type" (the type is gone). Everything else there goes on as it is: a cancel, a limit, a right. The replies are known by their place, as those of
the check of the types. They touch neither `affected` nor the count of what ended; a plain statement of a pipeline counts as kept only when its (2) has answered (`pairHolds`). `mayHaveRun` behind a failed (2) is true where the statement can have committed by itself: not plain, and outside a transaction. In a batch it is what the batch had kept before. The place of such a failure is that of the first statement whose value the check speaks for; of another error there, that of the last statement in front of it, as at the Sync.
The learned map stays, since the server is the one that was asked; the pool is told, and learns again. 42804, 22P07, 22P03 and 08P01 (`insufficient data left in message`: a field wants more bytes now) at the statement's own Parse or Bind, or among the rows of a COPY with composites, keep the server's text, with the way out behind it (`pairHint`), and the pool is told of them as well. A FATAL is not explained so: 08P01 is also what PgBouncer says when it lost its server.

**int2 and oid** (`wholeGoes`, `wholeInto`). `params()` has no function whose type is one of these, so `int4()` and `int8()` go to both, as a field, an element or a bound, and the number is written in the width of the place. One that does not fit is `Config` and not `Untyped`, as in a row of COPY: the type is right and the value is not. To an `int4` place goes `int4()` alone, as before. A list of `int2` or `oid` that is a parameter by itself is not written here but left to the server's casts. A range over one of them goes this way though there is no composite in it (`narrowEnds`), since its bounds cannot be copied.

## Asked for its place (ask.clvr)

The binary form of a list has the type of the elements in its head. So a list of a type that goes open needs the type of its place before it is written.

```
C: [BEGIN] Parse "" (the list open), Describe, Flush
S: ParseComplete, ParameterDescription, RowDescription or NoData
   the client looks: an answer that fits, a cancel, the time; writes the values
C: Parse "" (the list open again, or declared when it is a type of the database; a range declared), Bind, Describe, Execute, Sync
```

- **No Sync between them.** So both are one transaction, and the lock that the first Parse took on a table holds the types of its columns: an ALTER of another session waits. A function is not held. There the list stays open in the second Parse, and the server compares the oid in its head with the type that it finds then: another built-in type is 42804. It makes no such
  comparison for a type of the database, so those are declared, and a place that has changed is an error of the Parse. Never another value.
- **Who pays.** `build` finds the held value in the walk over the checks that it makes for every statement and gives back 0; `flight` goes to `askGo` then. An entry of the cache has the types from its first ParameterDescription, and a statement that hits one is written from them. The key has the types as the program gave them; a statement that is
  repeated after 0A000 or 26000 begins again with the program's values, so it asks again.
- **The types of an entry refuse nothing.** They are those of the time when it was made. A value that does not fit them, a single one too, sets `ask.due` in `build`, and the server is asked as if there were no entry. Its answer refuses too: the entry stays, for while it is there the next wrong value is found before anything runs; a miss would send a single one. Its answer fits: the entry goes
  (`askForget`; a pinned one leaves its mark, so the new one is pinned and `closePrepared()` ends it), the number of the text goes up as after 0A000, and the statement goes as a miss. `build` compares nothing for a miss, so no second question can come. After `uncached()` the entry is neither read nor touched. A call that fits its entry does nothing more than before.
- **In a series** the lists are first written from the types that are known. Those that do not fit an entry are asked for in a second round of questions, and the list is made anew from the answers; the entry goes before `serBuild` looks for it, or the hit would bind the new values to the old statement. A series that is refused whole leaves its entries. A single value alone is no hit there when it does not fit
  (`serBuild`) and goes with its own Parse.
- **How often.** A call has at most two flights, the second being the one repeat of `tryRepeat`, and each asks at most once: two questions at the very most. A series is not repeated and asks in two passes at most: first for the statements whose types are not known, then for those whose entry did not fit.
- **42804 at the Bind of a new entry** (`isOld`): a pooler has answered the Parse with the statement that it kept for this text, from before the table was changed. The entry goes and the number of the text goes up at once. The call is repeated when the server was asked in this very call (`ask.fit` is the number of the entry's name), for then the types are known to be right; the rules of the repeat
  for 0A000 hold: nothing has run, no transaction, once, time left. (A CHECK of a domain, or an IMMUTABLE function, that itself raises 42804 at the Bind runs twice in a call that asked, with nothing kept of the first time.) Other errors there (22P02, 22003) can be a wrong value of the program, which would make a new statement in the pooler each time: they change nothing, the entry stays, and the next error is one of a hit.
- **The rule for an element** is that of a row of COPY (`placeKind`, `colTakes`), and the bytes are those of the inner form with the oid of the place in the head; an element for a `jsonb[]` gets its byte of version. A NULL list goes to every list. So does an empty list of lines, which does not say what its elements are. An infinite interval is refused as in a row of COPY.
- **The other values** that go open are checked at the answer too. Alone they are checked when their statement is described, which is behind its Bind; beside a list that is asked for a misfit is found earlier, before the statement has run.
- **What the limit counts.** One count for both flights, without the time that it takes to write the values and to build the second message: `askMay` ends the count (`mark` 0) behind its look, and `leaving` begins it again when the statement goes, or the Sync of `askStop`. A flight that only asks is no statement that was kept (`noteEnd`), so a block (`pgWith`, `pool.use`) in which all was refused says `mayHaveRun` false.
- **Between the flights nothing has run and a Sync is owed.** Every way out sends it (`askStop`; `askSyncNow` for the time limit, which then cancels as always) and reads to the ReadyForQuery. A value that does not fit, a list too few or too many: the failure has `mayHaveRun` false. If the BEGIN of `begin()` went in front of the question, the transaction is open and good, and the
  next statement sends no BEGIN.
- **A cancel** that reaches the server while it waits for the second flight does nothing there, though `PgCancel.cancel()` has said true. So the client waits for a request that is under way, as before every flight, and looks whether the last one was sent to this call (`Cancel.hit`, the number of the call): then it is 57014, with the Sync alone. The number keeps a cancel for the call before
  from ending this one.
- **`statement_timeout`** runs from the first Parse to the Sync, so it can strike between the flights: the server answers the second flight with 57014 and runs none of it.
- **An answer that cannot be true** (fewer types than values, rows, an end that nobody asked for, anything behind the answer) is `Fail.Protocol`: the connection is closed and nothing was bound. (A FATAL there is no lie: the server may end a session at any time, and its SQLSTATE is told.) More types than values is a mistake of the program, `Fail.Config`.

**A batch and a pipeline** ask before anything else, also before the BEGIN of `begin()`: Parse and Describe of each different statement that needs it (compared with the last 64), 64 in a flight. Here a Sync stands behind the questions, one for all in a batch, one for each in a pipeline, so that one that fails does not hide the others. No lock lasts from the question to the
statement then; what changes a type in between, a statement of the same batch included, is found by the server as above.

- A batch is refused whole, with no statement of it sent, at the first value that does not fit or question that fails.
- In a pipeline such a statement fails alone. In its place goes its Sync and nothing else: the server answers a lone Sync with one ReadyForQuery, and so do PgBouncer 1.24.1 and 1.26.2 in transaction mode. The count of what is owed stays as it is, and at that ReadyForQuery the client gives the reason (`Ser.refAt`, `Ser.refs`), with the SQLSTATE when the question failed; an error at that place is `Fail.Protocol`.
- In a transaction that would hide the refusal: an error of the server fails the transaction, a statement that was left out does not, and a COMMIT would keep the rest. So a pipeline in a transaction, or behind `begin()`, or with a statement that begins one, is refused whole with no statement of it sent, wherever the misfit stands. The first word decides (`mayBegin`, the reading that `begin()` and `commit()` use, over blanks and comments);
  a text whose first word cannot be read counts as one that begins.

**What it costs**: one round trip and one parse more for a statement that is not in the cache. `tests/listask` has the server as the oracle for the values, `tests/listgate` a gate between client and server that holds the answer of a question back until something has happened (a time limit, an ALTER, a cancel), cuts the connection at every byte, and answers with lies.

## Dates (times.clvr)

`PgDate` (days) and `PgTimestamp` / `PgTimestamptz` (microseconds) hold the wire's number: the server's range is measured (a date -2,451,545 to 2,145,031,948 days, a timestamp -211,813,488,000,000,000 to
9,223,371,331,199,999,999 microseconds; one step beyond each is refused by the server, and by `dateAt` and `microsAt`, which the getters and `text()` share). The calendar is the standard library's
`daysFromCivil` and `dateTimeOfUnix`; this package does not repeat it. A day number to year, month and day and back, every day of the server's range, is tested by `tests/typestime days` (a window of the years
-4800 to 10000 always; the whole range with `--full`); a proof by the prover was tried and is in the notes of the build. The sub-microsecond part of a `DateTime` is cut towards the past: a `DateTime` is a calendar time
whose fraction is the part of its second after the start of the second, so dropping digits is a floor of the instant and never moves it into the next second; cutting towards zero of the number of microseconds
since 2000 would be the same thing after 2000 and move 1999-12-31 23:59:59.999999999 to 2000-01-01 00:00:00 before it.

## The NULL of a parameter

A NULL goes exactly as its value goes: the same declared type, or open. A float and a timestamp (and a timestamptz) go open, so their NULL does too (`params().float8(null)` is not a `float8` on the wire):
`UPDATE t SET n = coalesce($1, n)` would otherwise take the declared type for the whole expression and round a numeric column to a double, or shift a timestamp column by the zone, with no error.
The check of the described type is not made for the NULL of a float, which has no value that a type could change, with one exception: a place that is a built-in array type (`af = af || $1` would take the NULL for a
NULL list and append nothing, where the cast `$1::float8` appends a NULL element) is `Fail.Untyped` (kind `CK_FLOATNULL`, rule `checkFits(6, oid) = !builtinArray(oid)`). A NULL timestamp or timestamptz has the full check of the value. A
value and a NULL of one statement are one entry of the cache, each with its own check. `floatFits` takes float4, float8 and numeric only: a float written `2` would be an integer in an int2, int4 or int8 place
(`count(*) / $1` gives 3 for 7 rows with 2.0, and 22P02 with 2.5), so the integers are refused as `Untyped` with the cast in the message; with 2.5 at a miss the server's own 22P02 comes at Bind, before it describes the
statement. `tests/nullpar` runs every parameter function over neighbouring column types in five ways and compares the table before and after.

## Numeric (numeric.clvr)

`PgNumeric` keeps the digits of the wire (base 10000, the weight of the first, the scale) in private fields, so that no program can make a value that the server would not send; `pgNumeric(units, scale)` is the one constructor.
`numValid` is the one validation of the getter (`numAt`) and of `text()` (`numericText`), and it builds nothing: the width must be 8 plus 2 for each digit, a digit is at most 9999, the scale at most 16383, a number has no zero digit first or last, a zero is the plain zero
(positive, weight 0: the server always sends it so, measured over 230,000 values of a dozen computations), and NaN, Infinity and -Infinity have no digits and their weight and scale (the server sends the scale 32 with the two
infinities) are not read. A value that the server would accept in a lax form (leading zero digits) is refused here: the first wrong form is `Fail.Decode` with `::text` as the remedy, never a repair.
`units(scale)` goes digit by digit from the most significant, each digit g at the power 10^e, e = 4 (weight - i) + scale: a digit with e < 0 must divide by 10^-e (at most three places: a digit is below 10^4), a digit with e > 19
is an overflow (null), the sum is kept in a U64 with a check before every product and sum, and the sign is applied at the end (the magnitude 2^63 only for the negative end). There is no `Eq` on a PgNumeric (1.0 = 1.00 for
the server) and no conversion to a float. `tests/typesnum` has the server as the oracle for the text, the scale and the whole numbers at four scales over 3,000 values, and the edges by hand; the scripted server sends every
malformed form and the getter and `text()` must agree.

## Planted defects of the types (steps 1 to 6 of the types)

One line each: what was planted, which suite is red. The runners (`tests/copyplants.sh`, `tests/pool.sh plants`, `tests/book.sh plants`) run each suite once without a plant first, and stop when it is red: a suite that is red by itself is red with every plant, and shows nothing of it.

| the defect | red in |
|---|---|
| a timestamp is taken for a timestamptz (or a timestamptz for a timestamp, or the NULL of one unchecked); a list taken for any type; a hit, a miss, the pending failure of a series or the gate of a series hit checks floats only | `typespar`, `typestime`, `nullpar` |
| the NULL of a float checked as a float, or declared; a float taken for an integer; the NULL of a float for an array place not refused (hit, miss, batch, pipeline) | `nullpar` |
| numeric: a zero digit first or last accepted, NaN or an infinity with a digit, the scale limit moved, the infinity refused for its scale 32, the I64 minimum refused, a digit lost in `units()`, a zero with a sign or a weight, the text of NaN, the weight of the fraction off by one, a getter that takes any type | `typesnum` |
| uuid halves swapped, width not checked, upper case digits, declared as text, any type taken, `uuidOrNull` null for any NULL, length 37 accepted | `typesuuid`, `getters` |
| a list, a record or an advised SQL: 65 rules, each in `tests/listplants.txt` | `lists`, `listbytes`, `castloss` |
| a list whose type is asked for, and an entry of the cache whose types do not fit: 51 rules, each in `tests/askplants.txt` | `listask`, `listgate` |
| a range or a multirange, read, sent and in a typed row: 74 rules, each in `tests/rangeplants.txt` | `ranges`, `listbytes`, `listparts`, `copyrules` |
| a composite: 16 rules, each in `tests/compplants.txt` | `composites`, `typeslearn` |
| a composite as a parameter: 74 rules, each in `tests/compsendplants.txt` | `compsend`, `compgate`, `listparts` |
| a composite in a row of COPY, and `int2` and `oid` inside a value: 41 rules, each in `tests/copycompplants.txt` | `copycomp`, `compsend`, `ranges` |
| a list as a parameter: 41 rules, each in `tests/listplants.txt` | `listsend`, `listparts` |
| a list in a typed row: 22 rules, each in `tests/copyplants.txt` | `copylists` |
| a list: lower bound, flags, dimension count, element oid, trailing bytes, a NULL element returned silently, backslash not escaped, the list unchecked, declared `int4[]`, uuid halves swapped | `typesarr` |
| only the first of two checked parameters looked at (hit, miss, series gate, series pending failure); the message always naming $1; a timestamptz taken for a date place; a failure text that names the bare cast for a timestamp or date place; a number outside the range with a calendar time | `typestime` |
| dates: no check of the day of the month, rounding up, no floor correction, the BC suffix dropped, a timestamptz taken as a timestamp, the parameter unchecked, no range check of the wire | `typestime`, `getters` |
| learnTypes: a zero byte or the byte 01 of an enum read, a list taken for a learned scalar place, the domain chain cut, a failed call that keeps the map, an unknown type that says "not found", the catalogue read in a second place, citext not learned, the bare cast named for a time domain | `typeslearn` |
| time: 24:00:00 refused, a negative time read, the fraction's zeros kept, `pgTime` taking 24:00:00.000001. interval: infinity by one part, the `+` sign dropped, the fraction's zeros kept, the least micros written in the text that the server refuses, days and months swapped, the check taking any type or none, the NULL unchecked, years not split from months; the failure at a time place naming the bare cast for storing, or not saying that it wraps; a learned domain over interval refused | `typesti` |

## What the failure text names (error.clvr untypedText)

A timestamp and a timestamptz are one instant only when the zone says so; a bare cast between the two converts by the session's time zone, so the text for these two kinds depends on the type that was found. A timestamptz at a
timestamp place: give a timestamp (`params().timestamp`) or write `$1::timestamptz AT TIME ZONE 'UTC'`; at a date place: `params().date` or the same; a timestamp at a timestamptz place: `params().timestamptz` or
`$1::timestamp AT TIME ZONE 'UTC'`; at a date place: `params().date` or `$1::timestamp`; any other place (text, unknown, a type of the program's own, a domain): the bare cast, which is right there. `tests/typestime` runs every one
of these in a session in New York and looks at the stored value, and shows that the bare cast would have stored another (12:00+00 as 07:00, the 1st of July as the 30th of June). A number that is outside the server's
range (a `PgTimestamp` made by hand) has no calendar time, as it has no text: `dateTime()` is null, since the reader refuses such a number and it cannot come from the server.

The second of two checked parameters has its own tests (`typestime` "two checked parameters"): a single call, a hit (`mayHaveRun` false: nothing was sent), a block, a batch, a pipeline, a series that meets the entry, `prepare()` (which
runs nothing, so its Untyped says `mayHaveRun` false); the message names `$2`.

## A list in `= ANY`: the types (measured)

`col = ANY($1)` is hashed by the server when the column and the list are of one type, and searched one by one otherwise (measured on a table of a million rows, no index, `EXPLAIN ANALYZE`):
int4 against `int4[]` 38 ms for 1,000 ids and 54 ms for 100,000; int8 against `int8[]` 42 and 42 ms; int4 against `int8[]` 1,842 ms and 176,054 ms; int8 against `int4[]` 2,093 ms and 204,694 ms. With an index on the
column the three agree (0.2 ms for 1,000, 16 to 21 ms for 100,000). `int8Array` is declared `int8[]` (so that it fits an int4 column, an int8 column and an index of either), which is right for the answer and costs on a full
read of an int4 column: README says `$1::int4[]`, and `tests/typesarr` runs 100,000 ids over an int8 column and, with the cast, over an int4 column (the case that struck the limit of 30 s before).

The failure text for a place of a type of your own (an oid from 16384 on: a domain over timestamp, date, time or timestamptz, which the client cannot tell apart) gives both casts with their condition, for a `time` place it names the cast that is right there, and it never names the bare cast alone where it
stores a shifted value in a session whose zone is not UTC: a bare `$1::timestamptz` into a domain over timestamp, date or time, or into `time`, stores the zone's value, and a bare `$1::timestamp` into a domain over timestamptz stores the
wall clock as the zone's instant. The bare cast alone is named for text, varchar, unknown, a timestamp for `time` and a timestamptz for `timetz` (shown right). `tests/typestime` "the advice .. followed as INSERT and as SET" runs
the advice for each of these places and looks at the stored value.

For a `date` place both texts name `params().date` first and then the cast followed by `::date` (`($n::timestamp)::date`, `($n::timestamptz AT TIME ZONE 'UTC')::date`): right in INSERT, SET and a comparison, where the time of day counts and a cast alone
finds nothing at 02:00. The texts say "a bare cast would convert by the session's time zone", not one of the two casts, since a user is as likely to write the other. The tests of the text: `tests/typestime` "the advice .. followed as INSERT and as SET" (every place:
domains over the four types, time, timetz, text, varchar), "a date column in a comparison", "two checked parameters"; a timestamptz at a `time` place is refused (its plant, a timestamptz that fits a time, is red there); `units()` has the neighbours of 2^64 (the sum in
a U64 is checked before it adds); `numericOrNull` of a NULL int4 is Decode.

**What the server converts behind the cast.** An INSERT or an UPDATE converts the value of the cast to the type of the column without an error, and the text says what is lost by it: a float in a whole number is rounded (`$1::float8` stores 2.5 as 2; the
text names `round($1::float8)` and a column of another type, and the program decides), a timestamp in a domain over a date or a time keeps that part of it, a timestamptz in a `timetz` is the time of day in the session's zone, with that zone. While the
base type is not known the text gives it as a condition. A 2.5 on a statement that is not in the cache is the server's own 22P02, at Bind and before it describes the statement; 2.0, and any float at `prepare()` or at a hit, is the client's `Untyped`.
**Every cast that a text names, against every column type.** A cast is right beside one type of column and changes the value beside another, without an error: `::float8` into `numeric` keeps 15 digits, 0.1 in double precision is not the 0.1 of a `real` column, `::timestamp[]` into `timestamptz[]` goes by the zone
of the session, an infinity in a `time` column is a NULL. So the texts say one rule, the cast of the column's own type (`floatRule`; for lists `openWhy`), and one cast where `learnTypes()` has said what the domain is over. `tests/castloss` is the judge: for float8, float4, timestamp, timestamptz and interval, one value and
a list, it takes every cast that a text names and every type that takes its result in an INSERT (the pairs from `pg_cast` of the server at hand, and the text types), stores and compares awkward values in a session in Asia/Dubai, and lets the server say what became of them. What is lost must be told by the text, and the table
must be the one that was read (`tests/castloss/expected.txt`), so a new cast of a later server turns it red. The same for a column, a domain and a known domain of each type, and for a NULL float beside a list, where `list || $1::float8` would convert the elements that are there.
`tests/lists` (`adviceIn`) takes 32 places before `learnTypes()` and 31 after it, in a session in Asia/Dubai: the refusal must name the SQL, and the SQL, run with the value, must give the text that is written down for it.

## The types behind a pooler (typecheck.clvr)

The binary form of a list, a range or a multirange is written by what `learnTypes()` found. The server compares the oid in the head of a list with the type that the statement declared; a kept statement declares the old oid, so both agree, and a range names no type at all. When the server behind a pooler was exchanged for one in which the oid is another type, such a value was stored wrong without an error.
So a flight whose values were written by the learned map begins with a statement of our own: `SELECT .. WHERE 1 / (all of it holds)::int4 = 2`. It gives no row, and fails with 22012 when something does not hold. **It is safe because one flight stays on one server** (a pooler in transaction mode lets the server go at ReadyForQuery), and because the server skips everything behind an error to the Sync.
- **Order**: the Closes that are owed, the BEGIN of `begin()`, the check, the statement. Behind the BEGIN a failed check leaves the block failed, which is what the program believes. In a batch once, in a pipeline in each statement's part, since the server can change at each Sync. In a COPY of typed rows behind CopyDone: the types of the columns are known only when it has begun, and the server takes the rows back.
- **Which types**: those that the map was asked about for this flight (`chkNote`, called where it is asked), so a refusal by the map counts as well, and each type below them, down to a built-in one: the walk ends at a type that was seen and has no number of steps, since the writer takes the domains off a place and counts anew below it. A first use of `textArray()` or `interval()` does not ask before the flight; README says so. The value went as text there, and nothing is misread in a binary form.
- **The condition of a class stands once** and is the one by which `learnTypes()` gives the class, the input function of a text type included: COPY as binary passes that function by. `EXISTS` and no comparison of a value that was looked up, which would be NULL for a type that is gone, and 1 / NULL lets the statement pass. Every operator of these conditions and of the check is written with its schema, against a user's own in the `search_path`. The rest of the query of `learnTypes()` has plain ones: under a path that puts a user's operators in front of `pg_catalog` it can find fewer types, and a value of one that it did not find is refused as not known.
  The lookup of a type's function has two forms, written by one function from the same names (`sqlOwnFn`): `EXISTS` for the query, which goes through the catalogue, and a scalar subquery for the check, which looks at single types. With `EXISTS` a check for a list of an enum took 45 us more, nearly all of it planning; with the subquery `learnTypes()` took 39 ms and not 3. `tests/exchange` lets each of more than 1,000 learned types pass its own check on the server that was asked.
- **The replies are known by their place** (`chkTook`, `chkTookSer`) and no other rule of the parser sees them: they touch neither the count of the statements that ended, nor the affected rows, nor `mayHaveRun`, nor the repeat of a kept statement. An error at that place ran nothing of the user's, whatever it is and whatever step it names; only 22012 there means that the types differ. A FATAL there ends the connection and keeps the `mayHaveRun` of a lost one, since it can be a pooler's; its position, a place in our text, is not shown. For clever-pgwire the check is a request of its own, so its limit of 12 messages for one request stays with the statement, and a flight still has three Closes that are owed.
- **After a failure** the learned types and all kept statements go. PgBouncer has noted the name in the failed flight though no ParseComplete came, and ends a connection that parses it twice: the name does not come again, and a Close is owed for it. Owed Closes cannot pile up: a name owes one, a flight makes one name at the most and pays three.
- **The repeat of a kept statement** builds its flight anew, with its check: the server can be another one by then.
- **Only behind a pooler**: `learnTypes()` asks for `pg_backend_pid()` in its one query and compares it with the process that the login named (`Chk.direct`). PgBouncer names one of its own. The option `behindPooler()` and an announcement of PgBouncer can only add the check. The DISCARD PLANS of a first `learnTypes()` goes by the same three.
- **Cost**, through the client, kept statements, the loopback interface, PostgreSQL 17 on ARM64, medians of 9 rounds with and without the check in turn (us for a call; of a series for a statement; PgBouncer 1.24.1, and 1.26.2 within 2 us of it):

| | without | with |
|---|---|---|
| a range of one's own | 39 | 59 |
| a list of an enum | 38 | 102 |
| ten ranges of ten types | 55 | 149 |
| a batch of 100 ranges | 7.6 | 7.6 |
| a pipeline of 100 ranges | 7.8 | 24 |

Directly no check is sent. Statements that are not kept pay the same on top (a pipeline 21 us).

`tests/exchange` has two clusters behind PgBouncer in which the oids are the same and the types are not; `tests/exchangeplants.txt` breaks each of these rules once.

## learnTypes (api.clvr, row.clvr)

What the server says (a database with an enum, citext in a schema off the search path, domains over text, enum, timestamp, date, timestamptz, time, timetz, numeric and a domain, arrays of them, hstore, a composite, a range):
the receive function decides, in the language `internal`: `textrecv` for citext (as for text), `enum_recv` for an enum, `domain_recv` for a domain, `array_recv` for an array, `hstore_recv` is language `c`; a column of a domain is
described with its base type (a domain over an enum shows the enum's oid; a domain over a domain, the base's); a place that is a domain, and an array of a domain, carry the domain's own oid; a type dropped and made
again has another oid (16619 to 22667); a role without the right gets 42501. The unfiltered catalogue above oid 16383 is 4,040 rows in a database with 2,000 tables (the row types and arrays of the tables); the query keeps 26. Ranges come from `pg_range`: four rows for each type, the range with its subtype, its multirange with the range, and the list of each. Every type, function and operator of the query is written with `pg_catalog`, as in the two checks: a schema in front of it can have a type `oid` or an operator `=` of its own. The column `rngmultitypid` is read by `to_jsonb(r)->>'rngmultitypid'`, which gives NULL where a server has no such column instead of failing the call; only 17 was run.
**Composites** are the types whose row in `pg_class` has the `relkind` `c`, those of `CREATE TYPE .. AS`; the row types of tables are left out, for a database has as many as it has tables and `ROW(t.*)` reads such a row without a name. For each composite there is one row with its oid in `pg_class`, and one for each field that is not dropped, with its type and
its number in `pg_attribute`, in the order of the numbers. They lie in `Core.fields`, 12 bytes a composite (the number of its fields, its oid in `pg_class`, the number of its rows in `pg_attribute`) and 12 a field (type, number, version), and the map says where each begins (`fieldsOf`, `placesOf`). Reading needs none of that: a value carries the oids of its fields, and those count, so a type that was altered since is read as it is. The fields, the oid in `pg_class` and the numbers are for sending
(a check at the server asks for them by number). With 2,000 tables, 480 enums and 100 composites of five fields the call took 3.7 ms, and 2.8 ms in the version before, which did not ask for composites (the numbers and the oid come in rows that are there anyway). Since the query is made of the conditions of the check it takes a fifth less: 2.8 ms and not 3.4 with 200 enums. The call of `currtid2()` for each field is 0.9 µs: the same database went from 2.9 to 3.3 ms.
What the server does with bytes that were made before an ALTER: it describes them by the type of the moment. After `DROP` and `ADD ATTRIBUTE` the fields are NULL under the new oids, after `ALTER ATTRIBUTE .. TYPE` it answers 22P07; `tests/composites` (`change`) sees no value under a wrong oid, with a constant in a kept statement, for four pairs of types.
The map is in the `Row` (oids ascending, a class: 1 text, 5 text with an input function of its own, 2 enum, 3 domain, 4 array, 6 range, 7 multirange, 8 composite, and what each is over, or where its fields begin), found by a binary search, replaced as a whole by a call and emptied by a failed one; a row that was kept keeps the map it
was made with. `text()` of an oid from 16384 on: learned and text-like (through the domains) is read, with a refusal for a zero byte and for the single byte 01 of an enum; unknown without a call says "call learnTypes()", unknown after one
says that learnTypes() did not find it and a call again does, and a known non-text type is the old refusal with `::text`. The list kinds: a list for a place is refused when the type is learned and is no array (a domain over an array is an array).
The check of the described type asks the connection (`Core.checkOk`) and the texts of the failures ask what a type is over (`Core.typeBase`); a type that is not learned behaves as before. `tests/typeslearn` has the server as the oracle for all
of it, the scripted server for the zero byte and the byte 01, and a static check that only `learnTypes()` and a pool that is told to run the query, and that the catalogue is read in one place.

## time and interval (timeofday.clvr, interval.clvr)

What the server does with a time or an interval in each place (measured, PostgreSQL 17, a session in New York; the place, the type of the parameter left open and declared):

| place | a time, open | a time, declared `time` | an interval, open | an interval, declared `interval` |
|---|---|---|---|---|
| `time`, `interval`, text, varchar, a domain over `time` or `interval` column | stored as written (24:00:00 too) | the same | stored as written | the same |
| `timetz` column | stored with the session's zone | the same | server error (22007) | 42804 at Parse |
| `timestamp`, `timestamptz`, `date`, `int4` column | server error (22007, 22P02) | 42804 at Parse | `infinity` is stored in a timestamp, timestamptz or date; any other text is 22007 | 42804 at Parse |
| `time` column | | | server error (22007) | **assignment cast: `25:00:00` is stored as 01:00:00, months and days are dropped**, an infinite interval is an error |
| `$1 + interval`, `coalesce($1, tm)`, `tm = $1` | a time | a time | | |
| `date_trunc('hour', $1)`, `extract(hour FROM $1)`, `d + $1` | **42725 not unique** | a time | 42725 | an interval |
| `coalesce($1, iv)` | an interval (the time is converted) | 42804 | an interval | an interval |
| `SELECT $1`, `$1::text` | text | a time | text | an interval |

So a time goes **declared**: nothing in a place changes it, and open it is not usable in the functions whose argument is not unique; an interval goes as **text with its type open and the described type checked**
(`CK_INTERVAL`; a place whose described type is not 1186 is refused, but only when the server has read the text as that type: where it cannot (22007, 22P02, or 42725 for a function that is not unique) the server's own
error comes at every use and the check never speaks, so `Fail.Untyped` is what text places, `SELECT $1`, a domain that is not learned, a NULL, `infinity` at a timestamp and a value such as `02:00:00` at a `time` get;
a domain over an interval carries its own oid and is refused as an unknown type of the program's own **until `learnTypes()`**, after which it is a place for an interval), because declared it is converted without
a word by a `time` column, and open an infinite one is stored by a timestamp. The NULL is checked as the value is. At a miss the statement may have run by the time the check can look (`mayHaveRun`), as for the dates.

The wire: `time` is 8 bytes, the microseconds since midnight, 0 to 86,400,000,000 inclusive (the server sends and takes 24:00:00; 86,400,000,001 and the negatives are "time out of range" in COPY); the reader refuses
what the server would refuse. `interval` is 16 bytes: microseconds (8), days (4), months (4); `infinity` is all three at the I64 and I32 maximum and `-infinity` all three at the minimum; every other 16 bytes
(for instance the maximum months alone) are a finite interval that the server prints as such. The text is the style `postgres`: `N years`, `N mons`, `N days` with the plural for any count but 1, the sign repeated on each field and
a `+` in front of a positive field that follows a negative one, the time as `HH:MM:SS` with the fraction cut of trailing zeros, hours past 24 as they are, zero as `00:00:00`; the same for every `IntervalStyle` of the session
(`tests/typesti` reads 2,011 values in each of the four styles, and checks that the server's own text in the other three differs from it). The least microseconds (-9223372036854775808) have a text, `-2562047788:00:54.775808`,
that **the server's input refuses** (measured): a value is written to the server in units for that one number (`-2562047788 hours -54.775808 seconds`, which it reads), and `text()` keeps the server's own text.
The failure for an interval at a `time` place (a time column, a learned domain over time) names `params().time` for storing and says that an interval stored there loses its months and days and wraps at 24 hours, in
silence; it names `$n::interval` only for a comparison or a computation (`tests/typesti` follows the advice for INSERT, SET, `=` and `-` and looks at the value, and stores `1 day 25:00:00` through the bare cast to show
`01:00:00`). `ts - $1`, `tz - $1`, `d - $1` and `tm - $1` with a bare `$1` are taken by the server as the type of the column: for a timestamp, a timestamptz or a date it reads the text only when it can (`infinity`), and is otherwise at its own error 22007 at every use; a `time` is refused (`Untyped`) only for a text that reads as a time. A domain over interval is a place for an interval once learned
(`Core.checkOk`). Cost of a long map: no row copies it (one `Row` per connection holds three lists), and `tests/typeslearn` reads a learned enum among 1,000 against a read of text, alternating, and prints both times (they are information: a busy machine is no judge).
`PgInterval` has no `Eq` (so `==` is refused by the compiler): the server says `1 mon = 30 days`; there is no order for the same reason.
`tests/typesti`: the server as the oracle in New York for 3,005 times (the parts by `extract`, the micros by epoch), the edges by hand and what `pgTime` refuses, every place of the table above for a time and an interval with its
outcome (a hit after a miss, the infinity at every place that is not an interval), 2,011 intervals read and written back in each style (three numbers equal, text equal), the infinities, NULL, every other getter, and the scripted server for
widths 0 to 20, the edges of the range and 8 and 16 bytes of other types.

## COPY

src/copy.clvr, with hooks in core, pump, strike, tx and notify. The program pushes bytes (`put`), and `copyEnd()` is the only call that says that they are stored.

**The flight.** `copyFrom` sends Parse, Bind, Execute and **Flush, no Sync**: a server that reads data ignores a Sync, and a client that had sent one would wait for ever; and a statement that turns out to be no COPY FROM STDIN
can be given up before anything commits. Each COPY gets exactly one Sync: behind CopyDone, behind CopyFail, or alone after an error of the server. clever-pgwire counts them: `pgwire_wait` is WAIT_SYNC when one is owed, and it refuses any other.
The phases (`Cp.phase`): ASKED (no answer yet, the server may wait for a lock), DATA (the only one in which the program has the word), STOPPING, ENDING, FAILED. **An ErrorResponse ends DATA in the parser**, also when it comes in one read with the CopyInResponse.

**Sending.** One CopyData of at most 64 KiB is filled in place behind the room for its head. After each one the client looks once at the socket without waiting. While the socket takes nothing it reads, so that a server that
wants to be rid of its notices first does not stand still with us. After an error of the server the message that has begun is still sent to its end: the Sync behind a cut one would be read as data.

**What may be stored.** `copyMayRun(endLeft, reported, block)` in rules.clvr, with laws: true only when a byte of the ten of CopyDone and Sync has left, no ErrorResponse of the server spoke for the COPY, and no transaction block is open. A FATAL behind
"COPY n" does not speak for it: the commit is made by then, or waits for a standby.

| what happens | the call says | `mayHaveRun` | the connection |
|---|---|---|---|
| `copyFrom` with another first word | `Config`, nothing sent | false | stays |
| the statement is refused (no table, no right, row security) | `copyFrom` false: `Server` | false (*) | stays |
| `COPY .. TO STDOUT` | `Config`, names `copyTo()` | false | closed: it cannot be stopped otherwise |
| a COPY of a file or a program on the server | `Config` | true when the text has the word TO or PROGRAM | closed without a Sync, so nothing commits |
| another call while the COPY is open | `Busy`, nothing sent | false | COPY open; unseen, the next `put` or `copyEnd` gives it up |
| the server refuses a row | a later `put`, or `copyEnd`: `Server`, the row in `context` | false | stays |
| a deferred constraint fails | `copyEnd`: `Server` | false | stays |
| `copyStop()`, `rollback()` | true | - | stays |
| `close()`, the end of `pgWith`, `transaction` or `use` | `State` | false | closed (CopyFail, then Terminate), or rolled back |
| the limit strikes in `copyFrom` | `Timeout` after a cancel, 57014 | false (*) | stays |
| lost before the server has asked for data | `Closed` | false (*) | closed |
| the limit strikes while data waits to leave | `Timeout`, names `timeoutOnce` | false | closed |
| the limit strikes behind the end | `Timeout` after a cancel | false after its 57014, else true | stays when the end was read |
| a cancel of another task, `statement_timeout` | 57014 with the next bytes, never in a pause | false | stays |
| FATAL or the end of the stream among the data | `Closed`, with the SQLSTATE of the FATAL when one came | false | closed |
| the same behind the end | the same | **true** outside a block | closed |
| a session ended while its commit waits for a standby | `Closed`: PostgreSQL 17 sends no reason; PgBouncer says 08P01 | true, and it is stored | closed |

(*) With the word TO or PROGRAM in the text, also as a name, the rule of `exec()` holds until the CopyInResponse comes (`Cp.outside`): it says true, in a block too when the text can write a file or run a program, for a program may have run or a file may have been written, and no loss undoes that. The words are looked for, the statement is not parsed: a
`COPY .. FROM STDIN` with a column `to` says true there as well. From the CopyInResponse on it is a COPY like every other. A FATAL behind an error that has undone the COPY adds nothing, also in what `pgWith` and a pool add up; the same holds for a single statement, and for the refusal of one of the client's own checks. The rule is that of a lost connection (`noteLost`): a failure whose own `mayHaveRun` is false has said it.

`copyStop()` drops the 57014 that answers CopyFail. A failure of `put` stays until `err()`; `put` and `copyEnd` are false until the COPY is ended (FAILED), also when `err()` was called in between: a loop that looks at the failure and goes on must not end with true.

**Tests.** `copycut` cuts the connection after every byte and ends the session behind every message, against the table; `copycalls` has a case for each line above, `copyfake` a scripted server that also judges what the client sends (an error at every place, one that stops reading, notices
that must be read first); `copymem` sends 400 MB on a heap of 4 MiB, half of it in typed rows, and one typed row of 200 MB on 500 MiB; `poolcopy` works with a pool, directly and behind PgBouncer, each COPY compared with the rows; `copytx` has twelve clients behind PgBouncer in transaction mode outside a transaction, on three
connections to the server: every value says whose it is, of which COPY and which row, along its whole length; `copyout` compares what is said of a file or a program with `exec()` and with the file; the random suites of the pool have COPY among their calls. `copyplants1` to `3` break each rule once (`tests/copyplants.txt`).
**Not tested:** that `copyEnd` gets a last look at the limit of its own (`cancel.looked`).

## COPY TO STDOUT

`copyTo` is a result of `query()` with one column of bytea (`cpTo` in copy.clvr, two branches in `parse`). A CopyData is a row for `next()`; from the CopyOutResponse on `inside` is set, and everything that a result has holds: Busy, an unseen failure, `skip()`, the end of a block,
the time limit with its cancel, a message that is too long, the suspended form. So there is little of its own, and this is all of it:

**The flight** is that of `copyFrom`: Flush, no Sync. The first word does not tell the direction, and with a Sync behind it a `COPY .. FROM STDIN` would wait for ever, and a COPY of a file would have committed before we can refuse it. The Sync leaves when the CopyOutResponse
was read (`cpOwes`: `CP_OUT` and not `synced`), before anything behind it is parsed; that costs one round trip. The place that sends it is the one that sends it after an error, so the time limit that strikes in between sends it too. Exactly one for each COPY, as before.

**What may have run** is `mayRun`, the rule of `query()`, and not that of the ten bytes: `COPY (DELETE .. RETURNING ..) TO STDOUT` is kept without a byte more from us than the Sync. The statement counts as a plain one (`plain`: it cannot commit by itself), unless its text can write a file or run
a program (`toOutside` in rules.clvr). It says no only when that is certain: the word PROGRAM is nowhere, and STDOUT (or STDIN, which means the same there) is directly behind every word TO. So the ways to spell a string (`E'..'`, `U&'..'`, `$a$..$a$`) need not be known, and none can be forgotten; the TO of the statement is
always among those looked at, whatever a comment, a string or a name in front of it says. Else it says true like `exec()` as soon as its Execute has left, also after an error; a query with the text 'to x' in it does so for nothing. With the CopyOutResponse the server itself has said that there is no file, and the text does not matter any more.
**A file or a program beats the transaction.** `mayRun` says no to an error inside a block, because the rollback undoes the statement; it does not undo a file. So such a COPY has a rule of its own (`outsideMayRun`, with laws): true as soon as its Execute may have left, unless the server's error is of Parse, Bind or Describe, or of
the BEGIN in the same flight. No argument of it says whether a block is open. It holds for every call: `Core.outside` is set where `plain` is (`copyOutside`: the first word is COPY, then `toOutside`; any other first word costs that one comparison, and a plain statement not even that). In a series it is a class of its own
(5 in `stmtClass`): `keptAfter` says kept whatever came of it, and as the failure of a batch speaks for all its statements, one that ran is not forgotten there. Of a script only the text is known, and it says true when the word COPY and a target outside are anywhere in it.
What is NOT remembered is a COPY that worked and a later statement of the same transaction that fails: that failure speaks of its own statement, 40001 is retryable, and README says that such a block must not be repeated. `copyout` sends each of eight calls alone, after `begin()`, in `transaction()` and in the pool's, with 40001, 40P01,
22012 and 38000, runs the loop of README and counts what the program wrote.
`copyout` has 46 spellings, each compared with the file on the server. A function with an effect outside (`COPY (SELECT f()) TO STDOUT`) is treated as `query()` treats it.

**The cancel cannot strike the next statement.** `strike0` does not go on before the connection that carried the cancel was closed by the other side in order, which the server does behind the signal; if it does not see that, the first connection is closed. And it takes and parses all that is there before it sends one: with the end of the COPY
among that, none goes out (256 receives at most, then it does). `copyto` has both by force: a proxy that brings the cancel 1.5 s late, when the COPY is over, and the next statement running; and one that counts them.

**Leaving early.** `skip()` reads the rest, as for a query, and its true says that the statement has worked. The rest can be gigabytes, and the limit was said to be generous, so there is another way: `copyStop()` (`cpCut`) sends a cancel, by the code and under the conditions of the time limit (`strike0`, `mayCancel`), reads
what is on its way for the grace time at the most, and drops the 57014. Skipping is not turned into a cancel behind the program's back: a cancel undoes what the statement did and fails the transaction around it. Where the transaction is rolled back in any case, in `rollback()` and at the end of a block, the cancel is
used (`leaveResult`). `close()` closes: the server's next write fails and its session ends. A failure that nobody looked at makes the next `next()` read and drop the rest, as in a query: also there a cancel would fail a transaction that the program may want to go on with.

| what happens | the call says | `mayHaveRun` | the connection |
|---|---|---|---|
| another first word | `copyTo` false: `Config`, nothing sent | false | stays |
| refused (no table, no right, a wrong option) | `copyTo` false: `Server` | false | stays |
| `COPY .. FROM STDIN` | `copyTo` false: `Config`, by a CopyFail at once | false, nothing stored | stays |
| a COPY of a file or a program on the server | `copyTo` false: `Config` | true for `TO` a file and PROGRAM, false for `FROM` a file | closed without a Sync |
| an error among the pieces | those before it are given out, then `next` false: `Server` | false | stays |
| a deferred constraint fails | all pieces, then `next` false: `Server` | true, as `query()` says | stays |
| a cancel of another task, `statement_timeout` | 57014 behind the pieces that were on their way | false | stays |
| the limit strikes, in `copyTo` or later | `Timeout` after a cancel, 57014; names `timeoutOnce` | false after its 57014, else true | stays when the end was read |
| FATAL or the end of the stream | behind the pieces that had come, `next` false: `Closed` | true outside a block | closed |
| a piece longer than `maxMessage` | the same: `TooLarge` | true outside a block | closed |
| `skip()` | true at the end of the statement | - | stays |
| `copyStop()` | true: the reading has ended; whether the statement was undone is not known | - | stays |
| `rollback()` in a transaction | true: undone | - | stays |
| the cancel cannot be sent, or does not work within the grace time | `copyStop`, `rollback`, `transaction` false: `Closed` | true outside a block | closed |
| `copyStop()` behind the end | true, whatever `ok()` says; a failure that nobody has seen stays | - | stays |
| the end of `transaction` | `State` | false: rolled back | stays |
| `close()`, the end of `pgWith` or `use` | `State` | true: it may have ended by itself | closed |
| a call that sends something | `Busy`; seen, the COPY goes on; unseen, `next` is false and the rest is dropped | false; unseen, what the COPY did (`alsoRan`) | stays |
| `put`, `putRow`, `copyEnd` | `State`, the same | false | stays |
| `COPY .. TO STDOUT` in `query`, `exec`, `batch`, `pipeline`, `script` | `Protocol`, names `copyTo()` | true | closed |

**What `ok()` says behind the loop.** `ok()` is "nothing has failed since the last call that began", so it is true in the middle of a result, and after a `skip()` or `copyStop()` that worked. What a program relies on is the other direction: a loop `while (next())` that ended before the end of the data is never followed by `ok()` true. It holds because every way out of an open result but its end sets a failure and closes the result (`inside`) in one step, and `next()` forgets a failure that was seen only while a result is open; so a loop that is entered again fails again. `loopend` tries it for `copyTo` and for `query`.

**Tests.** `copyto` has a case for each line, and compares four formats of five sources with the file that the server writes by the same statement; `copycut` cuts the connection of a COPY TO that inserts after every byte and ends the session behind every message, against the table; `copyfake` has a scripted server that sends what PostgreSQL never does
(pieces that are no rows, empty ones, one byte at a time, an end without CopyDone) and judges what the client sends; `copymem` reads 540 MB on a heap of 4 MiB, 40 of them slowly; `poolcopy` leaves it open in a pool, `copytx` reads each COPY back behind PgBouncer, and the random blocks (`fuzz`) have it among their calls.

**Speed.** `tests/copytospeed.sh` (no suite; `SHAPE=wide` for the ten columns) compares the files byte for byte with those of `\copy`. One million rows, five rounds, ARM64, PostgreSQL 17, load 1.3, wall time against `\copy` in the same format, median and range: four columns binary 0.94 (0.82 to 1.08), text 0.95 (0.92 to 1.12); ten
columns binary 0.96 (0.92 to 1.07), text 0.96 (0.92 to 0.97). The processor time of the client was 0.87 to 0.95 of that of `psql`. `skip()` behind the first piece took 158, 498, 433 and 1,317 ms with 43, 128, 143 and 429 MB to come, `copyStop()` 0.7 to 0.8 ms in all four.

## Typed rows

`src/rows.clvr` has the table, the row and its functions, and knows no connection; `cpRows`, `cpColumns` and `cpRow` in copy.clvr join it to a COPY. Everything of "COPY" holds: the phases, the one Sync, `mayHaveRun`.

**The flight** is that of `copyFrom` with Parse and Describe of `INSERT INTO "points" DEFAULT VALUES RETURNING "x", "y"` in front, which is never bound and never run. So the types come with the answer to the COPY, for one round trip, and in its transaction: the lock that the Parse takes holds the
table's types to the end. Asked in a transaction before it, a `timestamp` could become a `timestamptz` in between; both are eight bytes, and the server would store another time without a word. The names are quoted by us and the text is ours, so the words TO and
PROGRAM in a name mean nothing here (`Cp.outside` stays false).
**Why an INSERT.** The Parse of a SELECT takes ACCESS SHARE, and the COPY then waits for ROW EXCLUSIVE as long as somebody holds the table (`LOCK .. IN SHARE MODE`, `CREATE INDEX`). When it wakes, the server looks the name up again: a table of the same name made meanwhile in an earlier schema, or put there by the
rename of two schemas (`.schema()` does not help), gets the rows, and a `timestamp` was stored nine hours off, with `copyEnd()` true. The Parse of the INSERT takes ROW EXCLUSIVE itself; if it has to wait, the look-up afterwards is its own, and the types are those of the table that the COPY finds. What remains is the moment
between two messages of one flight, for a name can be given to another table without touching the locked one; nothing in the protocol joins the two statements.
**What the question may do.** Parse analyses and rewrites, and no more: rights, triggers, defaults, sequences, policies and read-only transactions belong to the execution, which never comes. So a role needs no SELECT right, and every refusal is that of the COPY itself, but for: a rule ON INSERT DO INSTEAD, with or
without a condition, for which the rewriter forbids RETURNING (0A000; a DO ALSO rule passes, and so does one whose own RETURNING fits); and a view that takes no INSERT, which the COPY would refuse as well (55000 or 0A000 here, 42809 there). In 271 cases of tables, views, roles and settings nothing else was refused by the one and
taken by the other; `copyask` keeps 43 tables and views as six roles, each against `copyFrom`, and compares what the triggers, defaults and sequences left. The reason names `copyFrom()` for a table, and for a view the `INSTEAD OF INSERT` trigger without which COPY refuses it; it does not say that there is a rule, for a view with a computed column has the same SQLSTATE. A position in the texts of `copyRows` is not told (`position` 0): the program did not write them.

**A value is checked against its column** (`colTakes`, with laws) before a byte of the row can leave. All goes in the binary form of the column. Whole numbers are checked for their size (`wholeFits`) and written into `numeric` exactly; a float goes only into its own type;
the digits of `numeric()` are read here (`numWireText`), and what the server's own input takes besides digits, sign, point and exponent (white space, `0x1F`, `1_000`) is refused, not guessed. An infinite interval is refused: servers before 17 have none, and as far as we know
binary COPY would hand them the three numbers without a check; only 17 was tested. The failure names the ways as text, and `copyrules` goes them. The exponent has the bound of the server (2^30 - 1), and one beyond it is refused: a cut one can be made good by a million digits. A column whose binary form is not written here refuses `copyRows` with its name; the COPY is given up before its first byte of data.
**xml is refused with them**, though its binary form is only its text: the server's binary input reads the bytes in the encoding that the declaration of the document names, where its text input ignores that name. Our bytes are always UTF-8, so a document that names
another encoding would be stored as another one, with `copyEnd()` true. The declaration is not parsed here. A domain over xml comes as xml in the description; `xml[]` and a list of such a domain have types of their own, whose elements no row writes. `copyrows` tries all of them, with and without `learnTypes()`, and goes both ways round.

**A text type of a user** is taken when its input function is that of text, varchar, char or name, as learnTypes() finds it (class 1); with another one (class 5) INSERT and COPY as text go through a function that a COPY in binary does not call, so it is refused, through lists and domains (`rowOwnInput`: one step more than `learnedText` goes, for the list in front, and a walk without an end is a refusal). Reading and `params()` make no difference between the two.

**A refused row** stays as it is, sends no byte and gives the COPY up; `put` and `copyEnd` then say that failure. The 57014 that answers our CopyFail is not mixed into it. `r.err()` says before `putRow` what `putRow` would say, the number of the values too.

**No half a row.** A value is written behind the last one, and the place and the count move only when all of it fits. A refused value marks the row; what is called afterwards writes nothing, `clear()` puts the place back to the start, and only a row that is whole and not marked is copied into the
buffer of the COPY, in one piece. `copyrules` puts a refused value at any place among random rows (the last number of a list too), goes on in each way a program can, and compares the table row by row.

**Two copies of the connection** (`share`) have a buffer of the COPY each. So a row takes the turn of its copy as every other call does (`turns`), also in the common case below: the other copy is of no use from then on. Without that both would take rows, and the `copyEnd()` of one would be true
while the rows of the other are nowhere.
**A connection value without a socket has no COPY.** Whoever sets `h = 0` calls `cpGone()`: a copy took over (`current`), closed or lost (`settle`), given back (`rest`, the pool's block). Without it the phase stayed open, a failure that `err()` had shown was forgotten by the next `put()`, as it should be on a live connection, and
the rows went into a buffer that nobody sends. `cpGoesOn` looks at `h` as well. Only the first of these places can be seen from outside, and has a plant: close(), a loss inside a call of the COPY and a pool end the phase by themselves, and the call there is a guard for a way that is added later. `copyrules` goes on in five ways with each call as the first, twelve calls each, and lets three copies make random calls: when a `copyEnd()` is true the table has every row that any of them had taken.

**A list in a typed row** (`list`, `listOrNull`, `listFrom` of `PgCopyRow`). The kind of a list is `KC_LIST` and the kind of its elements, so every kind that a row writes has its list, and `cpColumns` sorts the elements with the rule for a single column. The block gets a `PgCopyRow` too, with the kind of the elements as its
one column: an element goes through the same function, the same `colTakes`, `wholeFits` and `numWireText` as a value of such a column, and there is no second table of what fits. What it wrote goes into the list by `draftValue`, which `list` of `params()` uses as well; so the rules of dimensions, lines, NULL and size, and their words, are one.

- *Exactly one value.* The row of the block has two more columns of the kind `KC_NONE`, which take nothing: a second value is refused, and the row is never whole, so `putRow` refuses it (it is of no COPY either). `col` is 0 for none, 1 for a value or a NULL, 2 for a line. The count is looked at when the block is over; `clear()` in the block begins again.
- *Null first.* As with `params()`, once for each list and at each depth, also for a NULL list. The type of the column is known here, so nothing is learned from it: it is for the block that is wrong only for null, or for elements, which else would show with the first list that is empty or the first that is not. It costs the same as there (an empty `list` 1,125 instructions more than an empty `int8Array`; 1,080 with `params()`).
- *Broken.* What is wrong in the block marks the row around it, with the column, the element or line and the reason; the block is not called again, nothing of the list is in the row, and `putRow` refuses it as any row that does not fit. A row that is broken before does not call the block at all.
- *Another row in the place of the block's own.* The block can assign to `w`. A row of a COPY is refused; one that was lent for a list of the same kind holds one value of that kind and is taken, whichever block wrote it.
- *The head* has the oid of the element type, of the domain when it is one. The server compares it only between built-in types; for a type of the database it goes by the column.
- *What is no list here*: `int2vector` and `oidvector`, whose form has the first index 0 and which are types of their own, `anyarray`, which no table of a user has, a domain over a list below another list, and lists of a type that no row writes (`inet`, multiranges, the row types of tables). They refuse `copyRows` with their name, before a byte.

An element costs about 270 instructions (`int8`), against 660 with `params()`, for the row is filled again and nothing is declared. A row without a list costs what it did (593 instructions for four columns).

**A composite in a typed row** (`composite` and its sisters of `PgCopyRow`). The block gets a row whose columns are the fields (`fieldsRowNew`, `PART_FIELDS`): their kinds and types are worked out once, when the COPY starts (`copyComps`), for each composite that a column reaches, at any depth. So a field goes through the same functions and the same `colTakes` as a column, and there is no second table of what fits. Each field that is done writes the head of the next one, its oid as `sentAs` gives it and its length (`fieldNext`).
The number of the fields is looked at when the block is over, and the block is never called for nothing: unlike a list, a composite has no case that would show only later. A field whose type no row writes has a kind of its own (`KC_ONLYNULL`), which takes `sqlNull()` and nothing else, so that one `inet` in a type does not shut out the column.
- *The check* is (2) of "Composites as parameters", behind CopyDone and in front of the Sync, where the COPY is not committed yet: CopyDone, [the types behind a pooler], (2), Sync. It speaks for all composites that the columns reach, whatever the rows held, and is left out when no row was sent.
- *There is no (1).* The client learns the types of the columns from the answer that opens the COPY, and from then on the server takes nothing but data. A (1) in front would need the types before, which is a round trip of its own for every COPY. So a type that was altered before the start is found at the end, with all rows on their way for nothing. Nothing is stored in either case.
- *What it costs*, 17.12 on ARM64, the loopback interface, nothing beside it, a type of five fields: 37 µs for a COPY of one row (94 and not 57), 39 for 1,000 rows (1.16 ms and not 1.12), and nothing that stands out of the noise for 1,000,000 (218 ms). The two checks of a single INSERT are 66 µs.
  Each dropped field of the type is a row in `pg_attribute` that (2) counts: 0.3 µs for one, 0.45 ms for 1,500 (the server lets a type have 1,600 in its life).
- *Rows without a composite*: against the version before, the client's own work for a row of six values went from 24 to 25 ns (there is one more comparison behind each value).
- *(2) is enough alone*: the two reasons for a (1) beside it are a CALL that commits and rows that go out, and a COPY in has neither. What a trigger wrote for a row goes with the COPY.

**The size.** A row grows by what a value needs, and a Buf doubles its memory by itself: a row of 200 MB, from one string of 20 MB, needed a heap of 480 MiB. A value of 2^30 - 1 bytes or more is `TooLarge`, the length that the server refuses; the version in front of a jsonb counts. The whole row has no limit
of its own here: the bytes of a list are more than what the server stores of it, so the server has to say it.

**Whose row is it?** A row and its COPY share an atomic that is made for each COPY, and `sameConn` tells whether two are one, as it does for connections. So a row of an earlier COPY, of another connection or of none is `State`, and no number has to be unique. `sameConn` counts on nobody else
counting in between; another task cannot, for the compiler refuses to share a row, or a connection, that a task has captured (tried three ways).

**The common case costs no clock and no socket** (`cpRowNow`): the row is whole, of this COPY, and fits what is left of the 64 KiB. Measured on ARM64 (release, one million rows into a new unlogged table, `fsync` off, five rounds, the client on one core and the server on two; medians):

| | an int8, an int4, a float8, a text of 20 (58 bytes) | ten columns, two numeric and three texts among them (177 bytes), two runs |
|---|---|---|
| wall time, `copyRows` to `psql \copy` in binary from a file | 0.92 | 0.98 and 1.00 |
| the same without the start and the login of both programs | 1.00 | 1.00 and 1.11 |
| client CPU for a row: all of it | 22 ns | 75 ns |
| .. of this the filling of the row alone | 15 ns | 59 ns |
| .. suspended, all of it | 32 ns | 82 ns |

So the two are about equal, and the server is the limit. The time of the client is that of the whole process and has the filling in it: with each row filled twice it goes from 22 to 39 ns, and from 75 to 129. The filling alone, a loop that never waits, takes as much processor time as wall time, 15 ns a row for one million
rows and for fifty. `tests/copyspeed.sh` measures it (`SHAPE=wide` for the ten columns); it is no suite.

**Tests.** `copyrows` compares random rows of 33 columns with INSERT by `params()` and by literals, and puts every function into every type of column; `copyrules` has the rules above; `copylists` has the lists; `copyask` has the question, with a second session that exchanges the table while the COPY waits; `copycut` cuts typed COPYs at every byte too; `copyfake` reads the binary format itself, with the end of the data at the last
bytes of the buffer, and answers with a CopyInResponse that does not fit the description; in `poolcopy` half of the COPYs are typed, and `once` and `fuzz` of the pool have them. 75 of the lines in `tests/copyplants.txt` are theirs. **Not tested:** servers before 17.

## Suspended calls (the twins)

What the language gives (CleverLang 0.4.3): a `suspend fun` can call a plain function, a plain function cannot call a suspended one, a lambda cannot suspend, and one body for both forms was refused in every shape tried (a suspended function with a
lambda parameter, a lambda that suspends, a generic suspended function). So a call that waits must exist twice, once for a thread and once for a task, and the second must not drift from the first. **The second is derived from the first by a tool, `tools/twins.pl`** (Perl: the container has it and
the suite that derives again runs in the gate), and every wait of the client is written by hand once.

**By hand (about 280 lines, each in the file of its original):** `waitForAsync`, `pumpOpenAsync` with `dialAsync`, `cancelsQuietAsync`, `cancelOnAsync`, `poolWaitAsync`, `pollerWaitAsync` (the one wait on a poller) and `takeAsync` of the pool (it says of itself that it holds no thread). They are the places where the client
asks the runtime to wait: `clvWaitReadUntil(handle, deadline, look)` on the socket for "readable", on the connection's own poller (which the reactor accepts as a handle) for "writable" and "readable or writable", `clvWaitTimer` for the millisecond between two looks of `cancelsQuietAsync`.
Every wait passes `pollAt(now, dl)` as its third argument: at most 5 ms from now, never past the deadline. The runtime of the C route cannot join a wait for a socket with a wait for a time and sleeps until that moment, so without the bound a call there takes its whole limit
(measured: 30 s for each of five lookups, with right answers); the default runtime ignores the argument. `tests/susp` is built both ways. The look-up of a host name is not suspended: `connectStart` blocks the thread for it (README says so, and nothing works around it). `connectStart` also starts only the first address of a name; when it fails at once and time is left, `dialAsync` asks `connectTimeout` once with what is left, which tries every address and holds the thread for that time at the most (a first address that never answers has used up the limit by then: the blocking call gives each address its share). The loop of `dialAsync` is bounded as the others are (`NO_PROGRESS_MAX`).

**Derived (`tools/twins.pl --write`, then `clever fmt`):** 97 functions in 14 files, about 2,200 lines. A twin has the body of its original, in which every call of a waiting function is a call of its twin (`NameAsync`), and stands in the file of its original after a marker line,
with the visibility of its original: nothing became public or internal for it (`Pg.core`, the fields of `PgCancel`, `Queries.a` and `Prepared.sql` stay private, which `tests/refused` shows: `h.key`, `h.pid`, `h.hostLen` and `q.a` do not compile). The tool derives what the entries reach and nothing else (the entries are in the tool: connect, one, maybe, exec, query,
next, skip, commit, rollback, prepare, queryPrepared, listen, unlisten, notify, notification, learnTypes, `PgCancel.cancel`), so the series internals that `step` reaches have twins and no public series call has. It **stops** (exit 2 and `file:line: reason`) at anything it does not know: a call by the name of a waiting
function whose receiver is not in its table; a waiting call inside a lambda; a twin that would reach a function that has no twin (`batch`, `pipeline`, `script`, `each`, `transaction`, `nextResult`, `endResult`, `finish`, `pgWith`: listed in the tool); a blocking primitive in a twin (`net.wait`, `net.connect`, `connectTimeout`, a sleep); a hand-written twin that is missing;
a function defined twice; a function other than a root or a hand-written suspended one that holds `.wait(`, `.connect(`, `.connectTimeout(`, `.connectStart(` or a sleep (a helper that waits would be called by a twin, whatever its capability is called); a call by the name of a waiting function on a receiver that the table types when the type has no such function (`var c = this.share()` is no `Core`); a waiting call in the text of a string; a number of `fun` words that differs from the definitions found (an indented one); a public function that waits and is neither an entry nor in NOTWIN. A comment above an original is not carried to its twin. The five originals whose twins are by hand (`waitFor`, `pumpOpen`, `cancelOn`, `cancelsQuiet`, `learnTypes`) have a digest each in `tools/twins.digest` (their text without comments and with its white space made one): when one of them changes the tool stops and says which twin to look at, and `tools/twins.pl --accept src/*.clvr` accepts the new text once the twin was looked at. `tests/twins.sh` derives into a copy, formats it and compares with `src/` byte for byte, and has eighteen controls (a changed twin, an unknown receiver, a blocking primitive, a missing hand-written twin, a call that has no twin), each found.

**What a suspended call keeps.** Everything that is state is in `Core`, which the twin shares with the original: the unseen failure, `mayHaveRun`, the time limit (`charge`, `timeLeft`, the cancel at its end and the grace time), the cache, the numbers of the calls. The twin differs from its original only where it waits. So the
rules are the original's, and they are shown, not argued: `tools/twins.pl --program` makes the same transformation on a test program (every function that reaches a waiting call becomes a suspended function, `main` too, and each such call outside a lambda its twin; a lambda stays blocking), and the existing suites run on the result:
`ASYNC=1 tests/run.sh --suite NAME` for live, tx, cache (its function `live`, which had 800 lines and a dozen connections, is cut into 27, one for each section: suspended in one piece the compiler is killed for memory), cancel, canceller, faults, listen, notices, getters, nullpar and the type suites, and through `tests/asyncmain.sh` for those that
build their program into a copy of the package (typespar, typesarr, typeslearn, cancelkey, cancelrace, notsleak). They are the suites a-NAME of `ASYNC_LANES` in tests/run.sh (live, tx, cache, cancel, canceller, faults, listen, notices, getters, nullpar, kill, rows, bytes, cancelkill, cachekill, pooler, model, cancelmodel, many, cachetx, the type suites, cancelkey, cancelrace, notsleak, and those of COPY), run by `--full` after the other lanes and alone by `--async`. The same counts, no wrong result. A wait on a poller that returns at once is not only a loss of processor time: the wall of the loops counts turns without progress and ends the call at 100,000 of them, so `tests/susp` has two checks that look at an outcome and not at a clock (16 MiB to a server that stops reading for 2.5 s, through tests/susp/slow.pl; a limit that strikes while the connection of the cancel ends 1.5 s late: Timeout, and the connection stays). Plants in the hand-written waits (the look without the 5 ms, a wait that does not wait, a poller that is not waited for, a cancel that is never sent, a gate that lets a cancel under way pass, the text of the failure to connect, learnTypes
that forgets after a refused call) are each red in the suite named, and green blocking.

**What is not suspended, and why.** `each`, `transaction` and `pgWith` take a lambda. `batch`, `pipeline`, `script`, `nextResult`, `endResult` and `finish` are not derived in this version (463 of the 1,878 lines of the first prototype, and the most intricate tests). `close`, the getters and `begin` do not wait.

**Cost for programs that never suspend:** none. A program that calls only blocking functions links no twin (the twins are not called and are not exported), so its size is that of before, and `tests/run.sh --suite bench` gives the same medians (section "Speed", measured before and after).

## The pool

Three files, each with one matter. `bookrules.clvr` decides (functions of numbers, 58 laws in `booklaws.clvr`), `book.clvr` keeps the state (a machine without I/O under one lock), `pool.clvr` does what the book says: it logs in, looks at a connection
before it is lent, waits at a bell and closes. `rest.clvr` says how a connection rests and wakes, `vault.clvr` keeps the password.

**The book.** A slot for each connection (empty, being opened, idle, out), a seat for each task that waits, a line in the order in which the tasks asked. Every call is one step under the lock, some tens of nanoseconds, and names one bell at the
most that has to be rung. What a caller could do in the wrong order is refused or cannot be written:

| What must be so | How |
|---|---|
| a connection lies in its slot before the book hears that it rests; it is closed before the book hears that its slot is empty | `give` and `retry` take a `Rests`, which only `slotLay` and `poolClosed` make |
| a bell is rung before `rang()`, and before the next step | `rang` takes the `Rung` of the one function that rings; a step that finds an unrung bell in the caller's words does nothing and answers `B_UNRUNG` or `G_UNRUNG` |
| who comes back to the line keeps his place | his turn stands with the slot; there is no parameter for it |
| nobody looks, or puts a bell, in a seat that is another's by now | a seat answers only to the turn that sits in it (`B_GONE`) |
| the bell is off before the look | one function waits (`poolLine`) and its twin is derived |
| who gives back learns nothing of the next lease | the answer of `give` holds no slot and no ticket |

A lease is a slot and a ticket; a ticket is never used twice, so an old lease names nothing. A login counts as open from the moment it is allowed, so there are never more sessions than `max`. The longest time out and the number of logins under way are in the
figures, so a login whose end nobody told would be seen. Who waits in vain (nothing is open, and the pause after a failed login outlasts his time) is told so and does not wait; of those in line only the first is called for it.

**A bell** is a poller (one of the system's handles) that watches a socket which is always writable: to ring is to turn the interest on, to silence is to turn it off. So a ring cannot be lost between the look and the sleep, and any task can ring for any other.
Without a handle for it the seat looks every 5 ms.

**How a connection rests.** A `Pg` has counters that its copies share and cannot lie in a lock, so it is taken apart: 48 words, three buffers and the learned types that are moved, and the numbers of the statement cache and, with `PgReset.Never`, its statements packed into bytes. It wakes as a new `Pg` in which
everything else has the value of a new connection. So a thing of the last user reaches the next one only if `rest.clvr` carries it, or if the server kept it. `tools/rest.list` names every field of the eight types of a connection with one word: 41 rest, 148 are new,
11 forbid resting, 4 are shared with the copies and handles of the last user; `tests/restlist.sh` is red when somebody adds a field and does not decide.

**The reset** is `DISCARD ALL`, and with it the client's table of statements is empty; only the counter of the names goes on. A list that keeps our prepared statements (`DISCARD ALL` without `DEALLOCATE ALL` and `DISCARD PLANS`) was tried and was wrong: PostgreSQL plans a statement again when `search_path` changes, but the types of open parameters stay as they were
first inferred, and constants, operators and `standard_conforming_strings` stay as they were first read (`DateStyle`, `TimeZone`, `IntervalStyle`), so the next user got wrong answers, and stored wrong values, without an error. `DISCARD PLANS` in the list repairs most of that and not all. It can go wrong too when the next user, not the last one, changes a setting before his first run. It goes out with `give` and is read by the next `take`, by pgwire like every other answer. `RR_WELL` is only an answer without an error, whole, outside a transaction and without a `client_encoding` other than UTF8. Anything else closes the connection. It has one second from
the moment before it was sent; what lies in the socket by then is read however late the next user comes (a connection that rested for an hour has its answer there), 16 times at the most. When the caller's own time ends before that, nothing is wrong with the connection: it lies down again with the bytes read so far, and he gets a `Fail.Timeout`.

**With `PgReset.Never`** nothing is sent, so the server keeps our named statements and the connection must know them: the entries, their pins, the Closes that are owed and the counter of the names rest with it. Without them each user would leave statements behind at the server, or a name would come twice (42P05).

**Learned types** belong to the pool or to nobody. With `learnTypes()` among the options `poolOpen` learns them on the new connection, with what is left of the time of the `take` and without a grace time; then the connection rests and wakes once, so that the first user finds nothing of that call. Without the option `give` forgets them. A connection that has lost them in such a pool (a user's own `learnTypes()` failed) is closed at `give`, and one whose user called `learnTypes()` himself learns once more before it is lent (`ownLearn`): he may have done it in a transaction that he rolled back.
**A type that is made later** (`Sought` in pool.clvr). The pool has a number, and a connection has the number that it read *before* it asked for the types, so a type that is met while it asks is not lost. A refusal because of an oid that nobody has learned is noted in the row (`strange`, 16 at the most, followed through domains, lists and ranges to the oid that is missing); `give` brings the notes to the pool.
An answer of `pool.one` and its like is read when its connection is back already, and it must not hold anything of the pool: many tasks have the pool, and reference counts are not atomic, so a share of the pool's object in the answer would be a race (0.4.3 let that through, 0.5.0 refuses it). So the pool looks at the answer's row itself before the program has it (`rowMeet`).
The oids of the columns come first: a built-in type is never sought (oids below 16384 are not learned), and a row without a record, a composite or a list of them is decided by its oids, with no value touched. Else it looks into the fields of records and the elements of lists of records, not into ranges. **Its limit is 1,000 values that have something inside**, counted breadth first, so 1,000 levels at the most too;
it has no limit of its own for bytes, since each head of a field is read once. Past the limit nothing is learned from this answer: the getter refuses the value as before, and no value is wrong. A value that is no right form ends the look into it, without a mark: the getter says it. The look counts no misfit and is not the program's look at the answer: only `err()` is.
The pool learns then also when nobody reads the value: a type of no known kind that is selected and not read costs what one that is refused costs. Only a connection that learned under the current number counts: with an older one a newer answer is there already. The next `take` raises the number, and every connection whose number is another learns before it is lent, within `openLimit` as a login does. When that fails the connection is closed and the taker keeps his place; with less than 2 ms left nothing is asked and it is laid back.
A NULL of such a type counts as a value does: every getter, also in its form `..OrNull`, refuses it for its type and notes the oid (`nullMiss`; `readsType` is the one table of what each getter reads).
**An exchange of the server behind a pooler** is noticed when a value is sent, by the check of the types ("The types behind a pooler", above). The connection whose check failed has no types then and rests without them; `give` tells the pool (`Sought.differs`), which raises its number without the 64 places, since these oids are known, but with the pause of a second. So each connection learns before it is lent again, and none logs in anew. Whether a connection is direct rests with its learned types, as a flag; lost, it would mean "behind a pooler".
An oid that raised the number does not do so again for 30 seconds (`SOUGHT_NS`), whether it was found or not. Not for ever: a type can be there though the round did not find it, when its transaction is committed later (`PREPARE TRANSACTION`, whose connection goes back before the commit); not shorter: a program that reads a type of no known kind in each call pays one question more for each connection in that time.
Those oids have 64 places. When none is free, one that is met is dropped and raises nothing, until the time of a place is over: with a ring that overwrites the oldest, 17 types that nobody can learn drove 16 places round, and the pool asked every second. The price is that a type made meanwhile waits for a place, 30 seconds at the most.
Between two numbers lies a second (`SOUGHT_GAP_NS`), so that types made for a moment do not make each `take` ask; what is met meanwhile waits and is not dropped. The learned types and fields are moved into the slot and out of it, not packed. Other pools (pgx, asyncpg, sqlx) have a function of the program that runs at each login; here it is an option.

**A cancel of the last user.** A request of a `PgCancel` that is under way when the connection changes hands would strike the next user's statement. So `mayRest` first ends the session for the handles (`live` 0) and then compares the requests that began with those that ended; if they
differ, or one was given up, the connection is closed. A request that begins later sees `live` 0 and sends nothing. The new user has atomics of his own, so no handle of the last one names his calls. This costs a login when a cancel is still under way at `give`.

**The password** rests in a lock as plain bytes. No type of the pool has a `Secret` field: the compiler counts each function that is given such a type as a secret one and erases its frame, the user's own functions too, and a suspended checkout then costs several times as much
(`tests/pool.sh ratio`: at most 1.3 times the plain one). What leaves the lock is a `Secret` again. `setPassword` and `shut` wipe it; `tests/pool.sh memory` reads the memory of a program: one copy while the pool is open, after `setPassword` one of the new and none of the old, none after `shut`, no key of the exchange at any time.

**Random numbers.** An `Rng` cannot lie in a value that tasks share. The nonces of the logins, the prefixes of the statement names and the dice of the pauses are HMAC-SHA-256 of a counter under a key of 32 bytes from the program's `Rng`; the counter moves under a lock. The number is
made to be sent, so `numberOf` declassifies it: the only site outside clever-sasl and clever-kdf.

| Suite | What it holds the pool to |
|---|---|
| `book` | laws, single cases, the simulation, a model in another language that sees only answers and rings, real threads; a plant for each rule |
| `pool` | against PostgreSQL 17 and a scripted server, blocking and suspended: 34 things that one user can leave behind, each with the cache off and on; 30 texts whose reading depends on the session that parsed them, each used five times by the next user; the pool behind PgBouncer in transaction mode, also with 24 tasks over 8 connections and 3 to the server, and two controls that must go wrong (`SET` in place of `SET LOCAL`, the cache on); ten connections with and without `learnTypes()`; a pool that learns again (`sought`: a type made later, sought in vain, used before its commit, met while another connection asks, a user's own `learnTypes()` in a transaction that is rolled back, every way to meet a type, a round that fails); 200 users with `Never`; 24 tasks that misbehave while the server crashes; single calls and blocks, with every way out of a block; another connection in the place of the block's own (`swap`: 899 blocks of 23 ways, by default and through C) and random blocks of `pool.transaction`, `pool.use`, `db.transaction` and `pgWith` (`fuzz`), half of which break no rule; 19 blocks of `use` and of `pgWith` whose answer must be about the whole block; the same through C; each answer to a reset, and none; a cancel in both gaps; the line without handles; 1,000 takes with failures of ten kinds and the same handles and sessions before and after; the memory; the ratio; ages, figures and `setPassword` (`age`); the question, with a scripted server that answers well, never, slowly, with an error, in a transaction, or cuts (`look`); `tend`, silence, `shut` with users out, with waiters, twice, from two tasks, during a login and during a question, and a password that changes under two logins, through a proxy (`tend`); each insert compared with the rows (`once`); a plant for each rule (`tests/pool/plants.txt`) |
| `restlist` | the list of fields |

**Calls without take and give** (`poolcalls.clvr`). `one`, `maybe`, `exec`: take, the statement, then the answer leaves the connection (`Core.answer`: the row with the buffer that it lies in, the failure, the count, the notices), and the connection, with a new buffer and the unread bytes, is given back. `use` and `transaction` note the lease before the block runs (`Loan`: slot, ticket, the two handles and the atomics that the copies share), so the connection comes back when the block closed it, gave it back, used a copy or put another connection in its place.

**A socket is closed once.** Built with `--via-c` the number of a closed socket is the next connection's a moment later (20 of 20 times in a probe; by the default route a closed handle stays invalid). So whoever closes the socket of a session writes `ENDED` into the counter that all copies share (`settle`, the end of `transaction()`, `poolCut`), and no copy uses or closes a number after that. `tests/pool.sh viac` has a connection of somebody else opened at that moment.

**Age and question** are decided in the book, in the one lock step that hands a connection out or takes it back. A slot has `dies` (`lifeEnd`: the life less a random part of its last eighth, from the number that the login has drawn already) and `heard` (the last moment at which the server is known to have answered). `restRule` says of one that rests: too old, to be asked, or good. The taker does what it says without the lock, and keeps his place when nothing comes of it. `give` closes what is too old, and one more that lies below and would not be seen by the takers, who get the one on top.

The question is an empty query (`askSend` in `rest.clvr`), read by the same function as a reset's answer (`resetRead`): anything but a clean end outside a transaction closes the connection. It leaves nothing at the server, and behind PgBouncer in transaction mode nothing at another's session either (`tests/pool.sh bouncer` and its 24 tasks ask before every take). Its bound is `askLimit`, a second or half of the time that is left; the limits of the user's options are not looked at. Under 1 ms no answer can come: then nobody asks, and the look at the socket decides (else a `wait` of 2 ms would never lend what has rested). A take whose time ends when it has a connection already gives it back as one of which nothing was heard, and tells the book (`late`), so that `timeouts` is the number of the takes that were told so. A `SELECT 1` would be the same round trip with a parse and a plan.
Who gets no answer logs in when he may (`idleFor`) and does not take the next that rests: with ten connections behind a dead proxy each try would cost him a second. Measured on one machine: a `take` of a connection at rest 21 microseconds, with the question 44; after all sessions were killed 5 ms (the login), behind a proxy that has gone silent 1.02 s once, and then 0.3 ms.

**The second for a reset** is long enough: measured (README, "What the next user finds"), only a thousand temporary tables beside 16 busy sessions needed more. A longer bound would make each take behind a silent server wait longer, and an option would be one more thing to get wrong.

**`tend`** is a waiter with a seat of its own (the 321st), so `shut` calls it as it calls the line and closes no handle before it has gone. It takes one connection at a time out of the book, the one that is due first and not the one on top, and lays it back in its old place, so the order of use does not change. It asks after 30 times the taker's second, and keeps the connection for `tendLimit` at the most, the answer to a reset that it reads included: a second or half of `wait`, so that a taker who comes meanwhile has the other half for a login; 2 ms at least, or a small `wait` would make every server a silent one. When the time went to the reset's answer, the connection is laid back as not heard. The model found what we had missed: a connection that comes to rest while `tend` sleeps can be due before it wakes; so who gives it back rings.

**`setPassword`.** The vault counts its passwords, a login carries the count of the one that it was given, and the book has the count of the one that is good now. A refusal (28P01, 28000) of an older count starts no pause, is not what the others are told, and sends its taker back to the line with his place. What holds is this: **a take that has time left is not refused because of the old password**, wherever `setPassword` stands. The steps are vault, book, last failure, each under a lock of its own, and between two of them the book may still say "refused". Two things make up for it. Who hears a refusal tells the book the vault's count before he says how his login ended. And every answer "refused" or "away" names the count under which the book decided it; who gets one reads the words, then the vault's count, and when that is newer he tells the book and asks again. In that order, because the words are erased only after the vault has the new count. Each round needs a newer password, so there is no end without one. A refusal of the new password that comes before the last step is kept (`LastLogin.note` takes over the count). `tests/pool.sh tend` stops `setPassword` after each step; the simulation does it at random and checks that whoever is refused is refused under the password that the vault has.

**The figures** are counted where the book learns of each thing. A `Rests` carries the reason for a closing and is made only by the function that closes. logins = open + the five reasons after every step: the simulation, the model and the cases ask it, `chaos`, `fuzz` and `once` at the end, `once` also against the number of connections that a proxy has seen.

**`once`** is the test for "nothing is sent twice": twelve tasks insert numbers through a proxy that goes silent and cuts, with ages, questions and `tend`. Each call is compared with the rows: one that went well has stored its number once, one with `mayHaveRun` false has stored nothing, one that may be tried again has stored nothing.

Not there: a least number of open connections. It would need logins that nobody asked for.
