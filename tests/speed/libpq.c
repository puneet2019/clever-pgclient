/* libpq.c: the same work as tests/speed/main.clvr, written in C on libpq (libpq.so.5, version 17), for tests/speed.sh.
 *
 *   libpq MODE DEPTH SECONDS CACHE KEYS SEED      MODE batch (one pipeline sync for the depth) or pipeline (a sync for each statement)
 *
 * What it does: connects, enters pipeline mode, sets the connection nonblocking, and for SECONDS seconds sends rounds of DEPTH statements `SELECT v FROM kv WHERE k = $1`
 * with the key as a binary int8 and the result in binary: PQsendQueryParams (the unnamed statement, parsed every time) when CACHE is 0, PQsendQueryPrepared (a statement
 * prepared once) when CACHE is not 0. The keys come from the same generator and seeds as our program, so the same keys. A round ends with PQsendPipelineSync once (batch)
 * or after each statement (pipeline); PQsendPipelineSync (libpq 17) does not flush, so the sends are flushed together: libpq's best form. It sends and reads at the same
 * time (poll on the socket, PQflush while writable, PQconsumeInput while readable), so it cannot deadlock. Every value is decoded from its 8 bytes, summed, and
 * checked against the key (v = 3 * k). It prints the same line as our program.
 * What it does not do, and our client does: no time limit for a call (a silent server hangs it, and so does a half-open connection), no bound on memory (libpq grows
 * its buffers with what is queued and with what comes), no knowledge of whether a statement may have run when the connection is lost (mayHaveRun), no one-line
 * failure value (it prints and stops), and the statements are not checked for a NUL or for too many parameters before they are sent.
 * libpq's headers are not in the image: the dozen functions and the few constants it needs are declared here, and every return value and PQlibVersion are checked.
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <poll.h>
#include <time.h>

typedef struct pg_conn PGconn;
typedef struct pg_result PGresult;
typedef unsigned int Oid;
extern int PQlibVersion(void);
extern PGconn *PQconnectdb(const char *conninfo);
extern int PQstatus(const PGconn *conn);
extern char *PQerrorMessage(const PGconn *conn);
extern void PQfinish(PGconn *conn);
extern int PQsocket(const PGconn *conn);
extern int PQsetnonblocking(PGconn *conn, int arg);
extern int PQenterPipelineMode(PGconn *conn);
extern int PQexitPipelineMode(PGconn *conn);
extern int PQsendQueryParams(PGconn *conn, const char *command, int nParams, const Oid *paramTypes, const char *const *paramValues,
                             const int *paramLengths, const int *paramFormats, int resultFormat);
extern int PQsendPrepare(PGconn *conn, const char *stmtName, const char *query, int nParams, const Oid *paramTypes);
extern int PQsendQueryPrepared(PGconn *conn, const char *stmtName, int nParams, const char *const *paramValues, const int *paramLengths,
                               const int *paramFormats, int resultFormat);
extern int PQpipelineSync(PGconn *conn);
extern int PQsendPipelineSync(PGconn *conn);
extern int PQflush(PGconn *conn);
extern int PQconsumeInput(PGconn *conn);
extern int PQisBusy(PGconn *conn);
extern PGresult *PQgetResult(PGconn *conn);
extern int PQresultStatus(const PGresult *res);
extern char *PQresultErrorMessage(const PGresult *res);
extern void PQclear(PGresult *res);
extern int PQntuples(const PGresult *res);
extern int PQnfields(const PGresult *res);
extern char *PQgetvalue(const PGresult *res, int row, int col);
extern int PQgetlength(const PGresult *res, int row, int col);

enum { CONNECTION_OK = 0 };
enum { PGRES_COMMAND_OK = 1, PGRES_TUPLES_OK = 2, PGRES_PIPELINE_SYNC = 10, PGRES_PIPELINE_ABORTED = 11 };
#define INT8OID 20

static void die(PGconn *c, const char *what) {
  fprintf(stderr, "libpq: %s: %s\n", what, c ? PQerrorMessage(c) : "");
  exit(2);
}
static uint64_t now_ns(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) { fprintf(stderr, "clock_gettime failed\n"); exit(2); }
  return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec;
}
static uint64_t num(const char *s) { return strtoull(s, NULL, 10); }
static void put_be64(char *p, int64_t v) { for (int i = 0; i < 8; i++) p[i] = (char)((uint64_t)v >> (56 - 8 * i)); }
static int64_t get_be64(const char *p) { uint64_t x = 0; for (int i = 0; i < 8; i++) x = (x << 8) | (unsigned char)p[i]; return (int64_t)x; }

int main(int argc, char **argv) {
  if (argc != 7) { fprintf(stderr, "usage: libpq MODE DEPTH SECONDS CACHE KEYS SEED\n"); return 2; }
  int pipeline = strcmp(argv[1], "pipeline") == 0;
  uint64_t depth = num(argv[2]), seconds = num(argv[3]), cache = num(argv[4]), keys = num(argv[5]);
  uint64_t seed = num(argv[6]) * 2654435761ull + 1ull;
  if (PQlibVersion() < 170000) { fprintf(stderr, "libpq: version %d is older than 17 (PQsendPipelineSync)\n", PQlibVersion()); return 2; }
  const char *port = getenv("PGPORT");
  char conninfo[256];
  snprintf(conninfo, sizeof conninfo, "host=127.0.0.1 port=%s user=postgres dbname=postgres", port ? port : "5432");
  PGconn *c = PQconnectdb(conninfo);
  if (c == NULL || PQstatus(c) != CONNECTION_OK) die(c, "connect");
  const char *sql = "SELECT v FROM kv WHERE k = $1";
  Oid types[1] = { INT8OID };
  if (cache != 0) {
    /* prepared once, outside pipeline mode, waited for */
    if (!PQsendPrepare(c, "s1", sql, 1, types)) die(c, "PQsendPrepare");
    PGresult *r;
    int got = 0;
    while ((r = PQgetResult(c)) != NULL) {
      if (PQresultStatus(r) != PGRES_COMMAND_OK) { fprintf(stderr, "libpq: prepare: %s\n", PQresultErrorMessage(r)); return 2; }
      got++;
      PQclear(r);
    }
    if (got != 1) { fprintf(stderr, "libpq: prepare gave %d results\n", got); return 2; }
  }
  if (!PQenterPipelineMode(c)) die(c, "PQenterPipelineMode");
  if (PQsetnonblocking(c, 1) != 0) die(c, "PQsetnonblocking");
  int fd = PQsocket(c);
  if (fd < 0) die(c, "PQsocket");

  char (*vals)[8] = malloc(depth * 8);
  int64_t *ks = malloc(depth * sizeof(int64_t));
  if (vals == NULL || ks == NULL) { fprintf(stderr, "libpq: out of memory\n"); return 2; }
  uint64_t t0 = now_ns(), limit = seconds * 1000000000ull;
  uint64_t statements = 0, rounds = 0, wrong = 0;
  int64_t sum = 0, want = 0;
  for (;;) {
    if (now_ns() - t0 >= limit) break;
    for (uint64_t i = 0; i < depth; i++) {
      seed = seed * 6364136223846793005ull + 1442695040888963407ull;
      ks[i] = (int64_t)((seed >> 33) % keys) + 1;
      put_be64(vals[i], ks[i]);
      const char *pv[1] = { vals[i] };
      int pl[1] = { 8 }, pf[1] = { 1 };
      int ok = cache != 0 ? PQsendQueryPrepared(c, "s1", 1, pv, pl, pf, 1) : PQsendQueryParams(c, sql, 1, types, pv, pl, pf, 1);
      if (!ok) die(c, "send");
      if (pipeline && !PQsendPipelineSync(c)) die(c, "PQsendPipelineSync");
    }
    if (!pipeline && !PQsendPipelineSync(c)) die(c, "PQsendPipelineSync");
    /* read while sending: flush while writable, consume while readable, and take every result that is complete */
    uint64_t results = 0, syncs = 0, wantSyncs = pipeline ? depth : 1;
    int flushed = 0;
    while (results < depth || syncs < wantSyncs) {
      if (!flushed) {
        int f = PQflush(c);
        if (f < 0) die(c, "PQflush");
        flushed = f == 0;
      }
      if (PQisBusy(c)) {
        struct pollfd p = { fd, (short)(POLLIN | (flushed ? 0 : POLLOUT)), 0 };
        int n = poll(&p, 1, 30000);
        if (n < 0) die(c, "poll");
        if (n == 0) { fprintf(stderr, "libpq: nothing in 30 s\n"); return 2; }
        if (p.revents & POLLIN) { if (!PQconsumeInput(c)) die(c, "PQconsumeInput"); }
        continue;
      }
      PGresult *r = PQgetResult(c);
      if (r == NULL) continue; /* the end of one statement's results in pipeline mode */
      int st = PQresultStatus(r);
      if (st == PGRES_TUPLES_OK) {
        if (PQntuples(r) == 1 && PQnfields(r) == 1 && PQgetlength(r, 0, 0) == 8) {
          sum += get_be64(PQgetvalue(r, 0, 0));
        } else {
          wrong++;
        }
        if (results < depth) want += 3 * ks[results];
        results++;
      } else if (st == PGRES_PIPELINE_SYNC) {
        syncs++;
      } else {
        fprintf(stderr, "libpq: result status %d: %s\n", st, PQresultErrorMessage(r));
        wrong++;
        results++;
      }
      PQclear(r);
      /* the next round may be sent once a flush is wanted again: a new send makes the buffer non-empty */
    }
    statements += depth;
    rounds++;
  }
  uint64_t ms = (now_ns() - t0) / 1000000ull;
  if (PQsetnonblocking(c, 0) != 0) die(c, "PQsetnonblocking");
  if (!PQexitPipelineMode(c)) die(c, "PQexitPipelineMode");
  PQfinish(c);
  printf("speed %zu depth %llu: %llu statements in %llu ms, %llu rounds, sum %lld want %lld wrong %llu\n", strlen(argv[1]), (unsigned long long)depth,
         (unsigned long long)statements, (unsigned long long)ms, (unsigned long long)rounds, (long long)sum, (long long)want, (unsigned long long)wrong);
  free(vals);
  free(ks);
  return (wrong == 0 && sum == want) ? 0 : 1;
}
