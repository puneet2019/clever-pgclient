#!/usr/bin/env bash
# The order of the steps of PgCancel.cancel (tests/cancelgap.sh, inside tests/pg.sh): the race of tests/cancelrace.sh on a copy of the package in which a delay of 4 ms is planted between the first look at the running call and the count of `begun`.
# A B that is cancelled while no request with B's number was sent is a hit: with the numbers of the calls 0, without them about one round in four.
exec bash "$(dirname "$0")/cancelrace.sh" gap
