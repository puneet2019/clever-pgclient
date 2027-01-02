#!/usr/bin/env bash
# tests/waitport.sh PORT [PID]: waits (up to 10 s) until something listens on 127.0.0.1:PORT, for the scripted servers (a slow, busy machine needs more than a fixed pause).
#   Without a PID: exits 0 when anything accepts a connection, 1 when nothing does (for a listener that is not our child, PgBouncer as a daemon: serieswk.sh with WK_POOL says so there).
#   With the PID of the process that was just started: exits 0 ONLY when that process (or one of its children: `timeout CMD &`) holds the listening socket (the inode of the LISTEN line of the port in
#   /proc/net/tcp is found among /proc/PID/fd), and exits 1 AT ONCE, with a line on stderr that names the port, when the process is gone or when somebody else holds the port: a proxy that
#   cannot bind must not let the suite work on through a foreign proxy against a foreign server.
# The ports, one owner each (the first line of every suite that starts a listener names its port; nobody counts into another range):
#   PGPORT        5432 and the fixed 5433 to 5492 of tests/run.sh: one PostgreSQL of one suite; the proxies of a suite are PGPORT + 200, + 300, + 301, + 302 (seriesk2, seriesd2, seriesfp, seriesal, serieswk, seriesexits' own are fixed below)
#   5600 to 5715  serieswk, seven runs side by side: PGPORT 5600 + 5 * i and its +300, +301, +302; 5700 to 5715 the same for the repeated runs of script
#   5510 to 5514  seriespieces, seriesfail, cancelkey, notices (one PostgreSQL each); 6171 the scripted server of notices (login), 6174 that of cancelkey, 6172 and 6173 its proxy for the shapes (PGPORT + 659, also 6156 under serieswall); 5515 cancel, whose scripted servers are 6740 to 6759 the scripted servers of canceller (PGPORT 5516), 6760 and 6761 its PgBouncers, 6770 to 6773 the scripted servers of cancelser (PGPORT 5517); 6700 to 6730 the scripted servers of cancel, 6731 its PgBouncer, 6732 and 6733 the servers of cancelkey block (none of them in the range of the series suites, which run beside)
#   5563 susp (PostgreSQL), 5763 its proxy tests/susp/slow.pl, 5863 its server on ::1 tests/susp/six.pl, 5764 and 5864 (the program and its control) tests/susp/hold.pl
#   5525 listgate (6150 its proxy tests/listgate/gate.pl), 5599 listask (6599 its PgBouncer), 5597 askplants (6152 the proxy)
#   5540 compsend (6540 its PgBouncer, 6640 tests/compsend/keep.pl), 5541 compsendplants (6541, 6641; 6177 and 6178 its proxies), 5542 compgate (6542 its PgBouncer, 6175 and 6176 its proxies tests/compgate/gate.pl)
#   5549 copycomp (6549 its PgBouncer, 6649 tests/copycomp/tap.pl), 5548 copycompplants (6548, 6648)
#   5614 exchange (6614 its PgBouncer), 5612 and 5613 exchangeplants (6612, 6613); 5640 to 5663 faults (one scripted server for each mode, counts up from 5640)
#   5575 copycut (6130 its proxy, 6131 its PgBouncer, 6132 a proxy in front of it), 5576 copycalls, 5577 copyfake (6133 the scripted server), 5578 poolcopy, 5582 copyout (6142 its proxy), 5583 copyrows, 5584 copyrules, 5589 copyask, 5590 loopend, 5579 copymem, 5585 copywide, 5587 copytx (6160 its PgBouncer), 5588 copyto (6161 to 6167 its proxy tests/copyto/px.pl; 5720, 5727 and 5734 and the six behind each: the same in copyplants1 to 3), 5580, 5581 and 5586 copyplants1 to 3 (their proxies 6134 to 6136, 6138 to 6140 and 6146 to 6148, the scripted servers 6137, 6141 and 6149)
#   5499 and 5799 the second server and proxy of seriesd2 (phase 6)
#   5701 to 5710  tx, 5801 to 5838 cache, 5840 to 5850 seriesx and bytes (5845 to 5849 seriesx servers, 5850 + c bytes), 5900 serieswk px (old)
#   6000 to 6122  tx and serieskill servers (6101, 6110, 6120, 6122)
#   6183 to 6196  the series suites with one fixed proxy each (seriesct 6183, seriescut 6186 and 6188, seriesplace 6187 and 6189, seriesfr 6190, seriesrest 6192, seriesmodel 6193, seriescnt2 6194, serieshg 6195, serieskept 6196)
#   6197          serieskp (was 6193: the same as seriesmodel)
#   6198          seriespb (was 6277: inside the range that seriesrq counts through)
#   6199          seriespieces (its server is 5510)
#   6200 to 6299  seriesrq (counts up from 6200)
#   6300 to 6399  seriesnet (counts up from 6300); 6391 seriesdc, 6392 seriesexits, 6394 seriesbf are fixed ports inside this range that seriesnet does not reach (it uses fewer than 91 ports)
#   6398, 6399   seriesnine (its proxies: dr.pl and px.pl); seriesnet, seriesrq and seriesclose stop with a WRONG line when their counter would reach another suite's port
#   6400 to 6499  seriesclose (6401 to 6498, round and round); 6499 getters (it was 6410, inside the range that seriesclose counts through: the guard found it); 6501 to 6504 the PgBouncers of pooler
#   6840 to 6843  sendgap (the scripted servers of lateA and lateB, in two forms); its PostgreSQL is PGPORT 5520
set -u
port=$1
pid=${2:-}
if [[ -z $pid ]]; then
  for _ in $(seq 100); do
    if (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; then exit 0; fi
    sleep 0.1
  done
  echo "   WRONG: waitport: nothing listens on port $port after 10 s" >&2
  exit 1
fi
hex=$(printf '%04X' "$port")
for _ in $(seq 100); do
  if ! kill -0 "$pid" 2> /dev/null; then
    other=$(awk -v h=":$hex" '$2 ~ h "$" && $4 == "0A" {print "yes"}' /proc/net/tcp /proc/net/tcp6 2> /dev/null | head -1)
    if [[ -n $other ]]; then
      echo "   WRONG: waitport: process $pid is gone and somebody else holds port $port (a foreign proxy or server): this suite would work against it" >&2
    else
      echo "   WRONG: waitport: process $pid is gone, nothing listens on port $port" >&2
    fi
    exit 1
  fi
  inodes=$(awk -v h=":$hex" '$2 ~ h "$" && $4 == "0A" {print $10}' /proc/net/tcp /proc/net/tcp6 2> /dev/null)
  if [[ -n $inodes ]]; then
    pids="$pid $(pgrep -P "$pid" 2> /dev/null | tr '\n' ' ')"
    for p in $pids; do
      for i in $inodes; do
        if ls -l "/proc/$p/fd" 2> /dev/null | grep -q "socket:\[$i\]"; then exit 0; fi
      done
    done
    # a listener exists and it is not ours: after a short moment (the process may still be about to take it over) this is the foreign proxy
    foreign=$((${foreign:-0} + 1))
    if [[ $foreign -ge 20 ]]; then
      echo "   WRONG: waitport: port $port is held by another process than $pid (a foreign proxy or server)" >&2
      exit 1
    fi
  fi
  sleep 0.1
done
echo "   WRONG: waitport: process $pid does not hold port $port after 10 s" >&2
exit 1
