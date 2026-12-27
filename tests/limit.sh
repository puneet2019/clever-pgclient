# sourced by the suites' scripts: tmo SECONDS CMD ARGS..: `timeout`, and a run that its limit stopped (exit code 124) says so in one line, with the name of the program and the last line it printed on its own
# (every suite's output goes to a log: the last line shows how far it came), instead of a failure that has to be worked out from a server log.
# The limit only catches a program that hangs, it is no judge of speed: three times what the script says, so that a slow or shared machine does not turn a right run red.
exec 9>&2
tmo() {
  local n=$(($1 * 3)); shift
  local t0=$SECONDS
  timeout "$n" "$@"
  local rc=$?
  if [[ $rc == 124 ]]; then echo "   WRONG: $(basename "$1") STOPPED by its limit of $n s (it ran $((SECONDS - t0)) s): the time limit, not a wrong result" >&9; fi
  # a test program that dies (a trap, a signal) is not a wrong result of its own: the code says what happened
  if [[ $rc -ge 2 && $rc != 124 ]]; then echo "   WRONG: $(basename "$1") ended with the exit code $rc (a crash of the test program, or a signal; 1 is its own verdict)" >&9; fi
  return $rc
}
