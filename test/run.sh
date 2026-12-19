#!/usr/bin/env bash
# Offline test runner: each fixtures/NAME.tsv is classified with --from-data and
# compared with NAME.out (stdout+stderr) and NAME.rc (exit code).
# Optional NAME.args holds extra flags (for example --deep or --json).
set -u
cd "$(dirname "$0")/.."

n=0
failed=0

# Hygiene of every report: no control byte but the newline may reach the terminal
# (control characters, C1, line/paragraph separators and bidirectional overrides),
# and a --json report is always valid JSON, on stdout alone.
CTRL_RE=$(printf '[\001-\010\013-\037\177]|\302[\200-\237]|\342\200[\250-\256]|\342\201[\246-\251]')
has_ctrl() { printf '%s\n' "$1" | LC_ALL=C grep -q -E "$CTRL_RE"; }
check_hygiene() { # NAME OUTPUT STDOUT-ONLY-OUTPUT ARGS
  local name="$1" out="$2" so="$3" args="$4"
  n=$((n + 1))
  case " $args " in
    *" --json "*)
      if ! printf '%s\n' "$so" | jq -e . >/dev/null 2>&1; then
        failed=$((failed + 1))
        echo "FAIL hygiene/$name (--json output is not valid JSON)"
        return
      fi ;;
  esac
  if has_ctrl "$out"; then
    failed=$((failed + 1))
    echo "FAIL hygiene/$name (a control byte reaches the output)"
    return
  fi
  echo "PASS hygiene/$name"
}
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
  so=$(./gh-did-it-run --from-data "$f" $args 2>/dev/null)
  check_hygiene "$(basename "$b")" "$got_out" "$so" "$args"
done

# Order independence: the verdict, the exit code and every report line must not
# depend on the order in which GraphQL returned the records (C and S lines).
# Every permutation of a fixture with 2 to 4 records is classified and compared
# (lines sorted, so only the content counts) with the same fixture in file order.
permute() { # permute PREFIX INDEX...: prints every ordering, indexes joined by "|"
  local pre="$1" i rest
  shift
  if [ $# -eq 0 ]; then printf '%s\n' "$pre"; return; fi
  for ((i = 1; i <= $#; i++)); do
    rest=("${@:1:i-1}" "${@:i+1}")
    permute "$pre${pre:+|}${!i}" "${rest[@]}"
  done
}
run_sorted() { # run_sorted FILE ARGS...: sorted report, then "rc=N" on the last line
  local file="$1" out rc
  shift
  out=$(./gh-did-it-run --from-data "$file" "$@" 2>&1)
  rc=$?
  printf '%s\n' "$out" | sort
  echo "rc=$rc"
}
for f in test/fixtures/*.tsv; do
  b=${f%.tsv}
  recs=()
  while IFS= read -r line; do recs+=("$line"); done < <(grep -E "^[CS]$(printf '\t')" "$f")
  nrec=${#recs[@]}
  if [ "$nrec" -lt 2 ] || [ "$nrec" -gt 4 ]; then continue; fi
  n=$((n + 1))
  args=()
  [ -f "$b.args" ] && read -r -a args <"$b.args"
  pdir=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-perm.XXXXXX")
  base=$(run_sorted "$f" "${args[@]+"${args[@]}"}")
  bad=""
  while IFS= read -r order; do
    {
      grep -v -E "^[CS]$(printf '\t')" "$f"
      IFS='|' read -r -a ix <<<"$order"
      for i in "${ix[@]}"; do printf '%s\n' "${recs[$i]}"; done
    } >"$pdir/d.tsv"
    if [ "$(run_sorted "$pdir/d.tsv" "${args[@]+"${args[@]}"}")" != "$base" ]; then bad="$order"; break; fi
  done < <(permute "" $(seq 0 $((nrec - 1))))
  rm -rf "$pdir"
  if [ -z "$bad" ]; then
    echo "PASS permute/$(basename "$b")"
  else
    failed=$((failed + 1))
    echo "FAIL permute/$(basename "$b") (order $bad changes the report or the exit code)"
  fi
done

# Cases that run the whole command against a test double of gh (test/fakebin/gh,
# no network). Each test/gh/NAME/ holds args, rc, out and the data the double serves.
for d in test/gh/*/; do
  d=${d%/}
  n=$((n + 1))
  args=$(cat "$d/args")
  want_rc=$(cat "$d/rc")
  got_out=$(PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/$d" ./gh-did-it-run $args 2>&1)
  got_rc=$?
  want_out=$(cat "$d/out")
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS gh/$(basename "$d")"
  else
    failed=$((failed + 1))
    echo "FAIL gh/$(basename "$d") (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi
  so=$(PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/$d" ./gh-did-it-run $args 2>/dev/null)
  check_hygiene "gh/$(basename "$d")" "$got_out" "$so" "$args"
done

# --keep DIR keeps the raw data; replaying it with --from-data gives the same output.
n=$((n + 1))
kdir=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-test.XXXXXX")
live=$(PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/test/gh/protection_403" \
  ./gh-did-it-run -R o/r 7 --keep "$kdir/kept" 2>/dev/null)
live_rc=$?
if [ -f "$kdir/kept/data.tsv" ]; then
  replay=$(./gh-did-it-run --from-data "$kdir/kept/data.tsv" 2>/dev/null)
  replay_rc=$?
else
  replay="(no kept data)"
  replay_rc=99
fi
rm -rf "$kdir"
if [ "$live_rc" = 2 ] && [ "$replay_rc" = 2 ] && [ "$live" = "$replay" ] &&
  [ "$live" = "$(grep -v "^gh did-it-run: warning" test/gh/protection_403/out)" ]; then
  echo "PASS keep_replay"
else
  failed=$((failed + 1))
  echo "FAIL keep_replay (live rc=$live_rc, replay rc=$replay_rc)"
  diff <(printf '%s\n' "$live") <(printf '%s\n' "$replay") | sed 's/^/    /' | head -20
fi

# The real gh writes the error body of a failed call on stdout. Whatever the
# call, that body must never reach the data the verdict is computed from.
for d in test/gh/*/; do
  d=${d%/}
  ls "$d"/*.failbody >/dev/null 2>&1 || continue
  n=$((n + 1))
  kd=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-keep.XXXXXX")
  PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/$d" ./gh-did-it-run $(cat "$d/args") --keep "$kd/k" >/dev/null 2>&1
  if [ -f "$kd/k/data.tsv" ] && ! grep -q '^{' "$kd/k/data.tsv"; then
    echo "PASS body_not_in_data/$(basename "$d")"
  else
    failed=$((failed + 1))
    echo "FAIL body_not_in_data/$(basename "$d") (an error body reached the data)"
  fi
  rm -rf "$kd"
done

# An unexpected failure inside the tool (here: its temp directory vanishes) must
# end loudly with exit 2 and the failing command on stderr, never a silent exit 1.
n=$((n + 1))
vd=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-vanish.XXXXXX")
err=$(TMPDIR="$vd" FAKE_GH_VANISH_TMP="$vd" PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/test/gh/default_pr" \
  ./gh-did-it-run -R o/r 7 2>&1 >/dev/null)
vrc=$?
rm -rf "$vd"
case "$err" in
  *"gh did-it-run: unexpected failure (exit "*") at line "*) vok=1 ;;
  *) vok=0 ;;
esac
if [ "$vrc" = 2 ] && [ "$vok" = 1 ]; then
  echo "PASS unexpected_failure_is_loud"
else
  failed=$((failed + 1))
  echo "FAIL unexpected_failure_is_loud (rc=$vrc, stderr=$err)"
fi

# Without jq on the machine (the tool finds none; the double of gh keeps its own): the data
# file and the error messages get the same cleaning, or a clear refusal (exit 2), never a
# CLEAN verdict on a name that was not cleaned. Every ctrl_* fixture is replayed this way
# (NAME.nojq.out / NAME.nojq.rc when the answer differs from the one given with jq), then the
# cases of test/nojq/ (same layout as test/gh/).
real_jq=$(type -P jq)
nojq=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-nojq.XXXXXX")
for t in awk tr cut head tail cmp mktemp cat grep rm mkdir cp mv sed sort env dirname basename date wc bash; do
  ln -s "$(type -P $t)" "$nojq/$t"
done
ln -s "$PWD/test/fakebin/gh" "$nojq/gh"
for f in test/fixtures/ctrl_*.tsv; do
  b=${f%.tsv}
  n=$((n + 1))
  args=""
  [ -f "$b.args" ] && args=$(cat "$b.args")
  want_out_f="$b.out"; [ -f "$b.nojq.out" ] && want_out_f="$b.nojq.out"
  want_rc_f="$b.rc"; [ -f "$b.nojq.rc" ] && want_rc_f="$b.nojq.rc"
  want_rc=$(cat "$want_rc_f")
  ntd=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-ntd.XXXXXX")
  got_out=$(TMPDIR="$ntd" PATH="$nojq" ./gh-did-it-run --from-data "$f" $args 2>&1)
  got_rc=$?
  left=$(ls -A "$ntd" | wc -l)
  rm -rf "$ntd"
  n=$((n + 1))
  if [ "$left" -ne 0 ]; then
    failed=$((failed + 1))
    echo "FAIL nojq/$(basename "$b") leaves $left temporary file(s) behind"
  else
    echo "PASS nojq/$(basename "$b") leaves nothing behind"
  fi
  want_out=$(cat "$want_out_f")
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS nojq/$(basename "$b")"
  else
    failed=$((failed + 1))
    echo "FAIL nojq/$(basename "$b") (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi
  so=$(PATH="$nojq" ./gh-did-it-run --from-data "$f" $args 2>/dev/null)
  check_hygiene "nojq/$(basename "$b")" "$got_out" "$so" "$args"
done
for d in test/nojq/*/; do
  d=${d%/}
  n=$((n + 1))
  args=$(cat "$d/args")
  want_rc=$(cat "$d/rc")
  got_out=$(PATH="$nojq" FAKE_JQ="$real_jq" FAKE_GH_DIR="$PWD/$d" ./gh-did-it-run $args 2>&1)
  got_rc=$?
  want_out=$(cat "$d/out")
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS nojq/$(basename "$d")"
  else
    failed=$((failed + 1))
    echo "FAIL nojq/$(basename "$d") (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi
  so=$(PATH="$nojq" FAKE_JQ="$real_jq" FAKE_GH_DIR="$PWD/$d" ./gh-did-it-run $args 2>/dev/null)
  check_hygiene "nojq/$(basename "$d")" "$got_out" "$so" "$args"
done
# A temporary file that cannot be created without jq ends with exit 2 and a message that
# carries the tool's prefix (here a mktemp that fails only for the cleaning file).
nm=$(mktemp -d "${TMPDIR:-/tmp}/did-it-run-nm.XXXXXX")
for t in "$nojq"/*; do ln -s "$(readlink "$t")" "$nm/$(basename "$t")"; done
rm -f "$nm/mktemp"
real_mktemp=$(type -P mktemp)
printf '#!/bin/bash\ncase "$*" in *did-it-run-c.*) echo "mktemp: stub failure" >&2; exit 1 ;; esac\nexec %s "$@"\n' "$real_mktemp" >"$nm/mktemp"
chmod +x "$nm/mktemp"
n=$((n + 1))
merr=$(PATH="$nm" ./gh-did-it-run --from-data test/fixtures/ctrl_nul.tsv 2>&1 >/dev/null)
mrc=$?
rm -rf "$nm"
case "$merr" in
  *"gh did-it-run: cannot create a temporary file"*) mok=1 ;;
  *) mok=0 ;;
esac
if [ "$mrc" = 2 ] && [ "$mok" = 1 ]; then
  echo "PASS nojq/mktemp_failure_has_prefix"
else
  failed=$((failed + 1))
  echo "FAIL nojq/mktemp_failure_has_prefix (rc=$mrc, stderr=$merr)"
fi
rm -rf "$nojq"

# GH_HOST names another host: an address on github.com is refused, never read there.
n=$((n + 1))
hout=$(GH_HOST=ghe.example.com PATH="$PWD/test/fakebin:$PATH" FAKE_GH_DIR="$PWD/test/gh/url_plain" \
  ./gh-did-it-run https://github.com/o/r/pull/7 2>&1)
hrc=$?
case "$hout" in
  "gh did-it-run: GH_HOST is ghe.example.com"*) hok=1 ;;
  *) hok=0 ;;
esac
if [ "$hrc" = 2 ] && [ "$hok" = 1 ]; then
  echo "PASS url_refused_with_other_gh_host"
else
  failed=$((failed + 1))
  echo "FAIL url_refused_with_other_gh_host (rc=$hrc, out=$hout)"
fi

if [ "$n" -eq 0 ]; then
  echo "BLOCKED: no fixture found" >&2
  exit 2
fi
echo "$((n - failed))/$n passed"
[ "$failed" -eq 0 ]
