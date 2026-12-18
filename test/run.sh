#!/usr/bin/env bash
# Offline test runner: each fixtures/NAME.tsv is classified with --from-data and
# compared with NAME.out (stdout+stderr) and NAME.rc (exit code).
# Optional NAME.args holds extra flags (for example --deep or --json).
set -u
cd "$(dirname "$0")/.."

n=0
failed=0
for f in test/fixtures/*.tsv; do
  b=${f%.tsv}
  n=$((n + 1))
  args=""
  [ -f "$b.args" ] && args=$(cat "$b.args")
  want_rc=$(cat "$b.rc")
  got_out=$(./gh-did-it-run --from-data "$f" $args 2>&1)
  got_rc=$?
  want_out=$(cat "$b.out")
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS $(basename "$b")"
  else
    failed=$((failed + 1))
    echo "FAIL $(basename "$b") (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi
done

if [ "$n" -eq 0 ]; then
  echo "BLOCKED: no fixture found" >&2
  exit 2
fi
echo "$((n - failed))/$n passed"
[ "$failed" -eq 0 ]
