#!/bin/sh
# Runs every spec at once, or only those given. Fails if any of them does.
#     tests/all.sh [spec...]
cd "$(dirname "$0")" || exit 1
[ $# -gt 0 ] || set -- *_spec.lua
pids=
for spec; do
	{
		out=$(timeout "${TIMEOUT:-60}" nvim --clean --headless -l run.lua "$PWD/$(basename "$spec")" 2>&1)
		code=$?
		printf '== %s\n%s\n' "$(basename "$spec")" "$out"
		exit $code
	} &
	pids="$pids $!"
done
status=0
for pid in $pids; do
	wait "$pid" || status=1
done
exit $status
