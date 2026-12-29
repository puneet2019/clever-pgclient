#!/usr/bin/env bash
# What a cached statement keeps of the settings in which the server read it: tests/settings.sh BINARY, inside tests/pg.sh. README, "The statement cache, and poolers", says what this shows: one connection whose settings change
# between two uses of a text, and two clients behind PgBouncer 1.24.1 in transaction mode with one server connection that keeps statements by their text (max_prepared_statements at its default, 200).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
D=$(mktemp -d)
bad=0
trap '[[ -e $D/pid ]] && kill "$(cat "$D/pid")" 2> /dev/null; rm -rf "$D"' EXIT
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d shop -c "CREATE SCHEMA mine; CREATE TABLE public.ev (at timestamp); INSERT INTO public.ev VALUES ('2026-01-02 09:00'), ('2026-01-02 15:00');
  CREATE TABLE mine.ev (at date); INSERT INTO mine.ev SELECT at FROM public.ev; CREATE TABLE public.acc (owner text); INSERT INTO public.acc VALUES ('public'); CREATE TABLE mine.acc (owner text); INSERT INTO mine.acc VALUES ('mine')" || exit 1
tmo 60 "$bin" 1 "$PGPORT" > "$D/one.log" 2>&1 || bad=1
sed 's/^/   /' "$D/one.log"
port=$((PGPORT + 200))
printf '"postgres" ""\n' > "$D/users"
printf '%s\n' '[databases]' "shop = host=127.0.0.1 port=$PGPORT" '[pgbouncer]' 'listen_addr = 127.0.0.1' "listen_port = $port" 'unix_socket_dir =' 'auth_type = trust' \
  "auth_file = $D/users" 'pool_mode = transaction' 'default_pool_size = 1' "logfile = $D/pb.log" "pidfile = $D/pid" > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" || exit 1
"$(dirname "$0")/waitport.sh" "$port" "$(cat "$D/pid")" || exit 1
tmo 60 "$bin" 2 "$port" > "$D/two.log" 2>&1 || bad=1
sed 's/^/   /' "$D/two.log"
exit $bad
