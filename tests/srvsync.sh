#!/usr/bin/env bash
# tests/srvsync.sh PORT LOG [PID]: waits (up to 20 s) until tests/cancel/srv.pl has handled everything that was sent to it before this call: a connection with the first message `ping` is sent, and the server logs `ping` when it reaches it,
# after the connections that were ready before (a pause of a guessed length before the log is counted is not trusted: a busy machine does not keep to it). Exits 1 when the server does not log it.
# The modes of the server that stop accepting (nolisten, closelisten, blackhole) cannot be pinged: with the PID of the server given, a connection that cannot be made while the server is alive is not an error, and one second is waited
# for the log instead (the only guess left, for those three modes, and said here).
port=$1
log=$2
pid=${3:-}
n=$(grep -ac '^ping$' "$log" 2> /dev/null || true)
if ! perl -MIO::Socket::INET -e '$s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => shift, Proto => "tcp", Timeout => 2) or exit 3; syswrite($s, pack("NN", 8, 99999999)); sysread($s, $b, 1); exit 0' "$port"; then
  if [[ -n $pid ]] && kill -0 "$pid" 2> /dev/null; then sleep 1; exit 0; fi
  echo "srvsync.sh: no connection to the server on port $port" >&2
  exit 1
fi
for _ in $(seq 400); do
  [[ $(grep -ac '^ping$' "$log" 2> /dev/null || true) -gt $n ]] && exit 0
  sleep 0.05
done
echo "srvsync.sh: the server on port $port did not log a ping in 20 s" >&2
exit 1
