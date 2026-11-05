#!/usr/bin/env bash
# Tests for scripts/ledger: the event grammar, enum checks and exit codes.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# new_run: print a fresh run dir with an empty ledger.md.
new_run() {
  local d
  d=$(new_tmp)
  : >"$d/ledger.md"
  printf '%s\n' "$d"
}

# ledger_rc <run-dir> <args...>: print the exit code of scripts/ledger.
ledger_rc() {
  local rc=0
  "$SCRIPTS/ledger" "$@" >/dev/null 2>&1 || rc=$?
  printf '%s\n' "$rc"
}

last_line() {
  tail -n 1 "$1/ledger.md"
}

test_run_start_appends_in_order() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" run start branch=omp/x base=main -- go
  assert_contains "$(last_line "$d")" ' run start branch=omp/x base=main -- go'
}

test_queued_and_fail_append() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" 01-a queued wave=1 deps=none
  "$SCRIPTS/ledger" "$d" 01-a fail round=1 blockers=1 majors=0 -- nope
  assert_eq 2 "$(wc -l <"$d/ledger.md" | tr -d ' ')" "two lines"
  assert_contains "$(last_line "$d")" ' 01-a fail round=1 blockers=1 majors=0 -- nope'
}

test_council_done_enum_and_missing_key() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" council done verdict=clean blockers=0
  assert_contains "$(last_line "$d")" ' council done verdict=clean blockers=0'
  assert_eq 2 "$(ledger_rc "$d" council done verdict=maybe blockers=0)" "bad verdict"
  assert_eq 2 "$(ledger_rc "$d" council done verdict=fix)" "missing blockers"
}

test_existing_rejections() {
  local d
  d=$(new_run)
  assert_eq 2 "$(ledger_rc "$d" run bogus)" "unknown event"
  assert_eq 2 "$(ledger_rc "$d" BAD queued wave=1 deps=none)" "bad subject"
  assert_eq 2 "$(ledger_rc "$d" 01-a fail round=x blockers=0 majors=0)" "non-integer"
}

test_plan_route_accepts_in_order() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" plan route mode=direct min=direct -- scoped ticket
  assert_contains "$(last_line "$d")" ' plan route mode=direct min=direct -- scoped ticket'
  "$SCRIPTS/ledger" "$d" plan route mode=plan min=investigate -- several modules
  assert_contains "$(last_line "$d")" ' plan route mode=plan min=investigate -- several modules'
}

test_plan_route_rejects() {
  local d
  d=$(new_run)
  assert_eq 2 "$(ledger_rc "$d" plan route mode=fast min=direct)" "unknown mode"
  assert_eq 2 "$(ledger_rc "$d" plan route mode=direct min=standard)" "level as min"
  assert_eq 2 "$(ledger_rc "$d" plan route mode=direct)" "missing min"
  assert_eq 0 "$(wc -c <"$d/ledger.md" | tr -d ' ')" "nothing written"
}

test_council_skipped() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" council skipped -- no council-level plan node
  assert_contains "$(last_line "$d")" ' council skipped -- no council-level plan node'
  assert_eq 2 "$(ledger_rc "$d" council skipped verdict=clean)" "no keys allowed"
}

test_depth_accepts_and_rejects() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" 01-a depth level=specialist min=standard reviewers=2
  assert_contains "$(last_line "$d")" ' 01-a depth level=specialist min=standard reviewers=2'
  assert_eq 2 "$(ledger_rc "$d" 01-a depth level=standard min=direct reviewers=1)" "route as min"
  assert_eq 2 "$(ledger_rc "$d" 01-a depth level=fast min=standard reviewers=1)" "unknown level"
  assert_eq 2 "$(ledger_rc "$d" 01-a depth level=specialist min=standard reviewers=0)" "zero reviewers"
  assert_eq 2 "$(ledger_rc "$d" 01-a depth level=specialist min=standard reviewers=x)" "non-integer reviewers"
  assert_eq 2 "$(ledger_rc "$d" 01-a depth level=specialist min=standard)" "missing reviewers"
}

test_escalate_accepts_and_rejects() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" 01-a escalate round=1 level=council -- token handling
  assert_contains "$(last_line "$d")" ' 01-a escalate round=1 level=council -- token handling'
  "$SCRIPTS/ledger" "$d" 01-a escalate round=0 level=specialist -- user asked
  assert_eq 2 "$(ledger_rc "$d" 01-a escalate round=1 level=standard -- token handling)" "standard rejected"
  assert_eq 2 "$(ledger_rc "$d" 01-a escalate round=1 level=none -- token handling)" "none rejected"
  assert_eq 2 "$(ledger_rc "$d" 01-a escalate level=council -- token handling)" "missing round"
  assert_eq 2 "$(ledger_rc "$d" 01-a escalate round=1 level=council)" "escalate without text rejected"
  assert_eq 2 "$(ledger_rc "$d" 01-a escalate round=1 level=specialist -- "  ")" "escalate with whitespace-only text rejected"
}

test_run_incomplete() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" run incomplete reason=elapsed -- out of time
  assert_contains "$(last_line "$d")" ' run incomplete reason=elapsed -- out of time'
  "$SCRIPTS/ledger" "$d" run incomplete reason=requirements
  assert_contains "$(last_line "$d")" ' run incomplete reason=requirements'
  assert_eq 2 "$(ledger_rc "$d" run incomplete)" "missing reason"
  assert_eq 2 "$(ledger_rc "$d" run incomplete reason=limit)" "bad reason"
  assert_eq 2 "$(ledger_rc "$d" run blocked)" "run blocked removed"
}

test_run_resume() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" run resume
  assert_contains "$(last_line "$d")" ' run resume'
  assert_eq 2 "$(ledger_rc "$d" run resume x=1)" "resume takes no keys"
}

test_run_checks() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" run checks sha=0123abc failed=0
  assert_contains "$(last_line "$d")" ' run checks sha=0123abc failed=0'
  "$SCRIPTS/ledger" "$d" run checks sha=0123456789abcdef0123456789abcdef01234567 failed=2
  assert_contains "$(last_line "$d")" ' failed=2'
  assert_eq 2 "$(ledger_rc "$d" run checks sha=XYZ1234 failed=0)" "non-hex sha"
  assert_eq 2 "$(ledger_rc "$d" run checks sha=ABCDEF1 failed=0)" "uppercase sha"
  assert_eq 2 "$(ledger_rc "$d" run checks sha=abc failed=0)" "short sha"
  assert_eq 2 "$(ledger_rc "$d" run checks sha=0123456789abcdef0123456789abcdef012345678 failed=0)" "41-char sha"
  assert_eq 2 "$(ledger_rc "$d" run checks sha=0123abc failed=-1)" "negative failed"
  assert_eq 2 "$(ledger_rc "$d" run checks sha=0123abc)" "missing failed"
  assert_eq 2 "$(ledger_rc "$d" run checks failed=0)" "missing sha"
}

test_ruled_removed() {
  local d
  d=$(new_run)
  assert_eq 2 "$(ledger_rc "$d" 01-a ruled round=4 findings=1)" "ruled removed"
}

test_refused_line_appends_nothing() {
  local d err rc=0
  d=$(new_run)
  err=$("$SCRIPTS/ledger" "$d" 01-a implement round=5 agent=Impl 2>&1 >/dev/null) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_contains "$err" 'ledger: refused: limit rounds:'
  assert_eq 0 "$(wc -l <"$d/ledger.md" | tr -d ' ')" "ledger stays empty"
  "$SCRIPTS/ledger" "$d" 01-a implement round=1 agent=Impl
  assert_eq 1 "$(wc -l <"$d/ledger.md" | tr -d ' ')" "allowed line appended"
}

test_ungated_events_still_append() {
  local d
  d=$(new_run)
  "$SCRIPTS/ledger" "$d" 01-a queued wave=1 deps=none
  "$SCRIPTS/ledger" "$d" 01-a fail round=9 blockers=1 majors=0
  "$SCRIPTS/ledger" "$d" council skipped
  assert_eq 3 "$(wc -l <"$d/ledger.md" | tr -d ' ')" "three lines"
}

test_parallel_implement_respects_concurrency() {
  local d n pids="" p ok=0 refused=0 rc
  d=$(new_run)
  printf '## Concurrency\n\n1\n' >"$d/policy.md"
  printf 'POLICY=%s\n' "$d/policy.md" >"$d/meta.env"
  for n in 1 2 3 4 5 6 7 8 9; do
    "$SCRIPTS/ledger" "$d" "0$n-n" implement round=1 agent=x >/dev/null 2>&1 &
    pids="$pids $!"
  done
  for p in $pids; do
    rc=0
    wait "$p" || rc=$?
    case "$rc" in
      0) ok=$((ok + 1)) ;;
      1) refused=$((refused + 1)) ;;
    esac
  done
  assert_eq 1 "$ok" "calls that appended"
  assert_eq 8 "$refused" "calls refused with exit 1"
  assert_eq 1 "$(grep -c ' implement ' "$d/ledger.md" || true)" "implement lines"
  [ ! -e "$d/.ledger.lock" ] || fail "lock left behind"
}

test_lock_released_on_refusal_and_usage_error() {
  local d
  d=$(new_run)
  assert_eq 1 "$(ledger_rc "$d" 01-a implement round=5 agent=x)" "refused"
  [ ! -e "$d/.ledger.lock" ] || fail "lock left after refusal"
  assert_eq 2 "$(ledger_rc "$d" 01-a implement round=x agent=x)" "usage error"
  [ ! -e "$d/.ledger.lock" ] || fail "lock left after usage error"
  assert_eq 0 "$(ledger_rc "$d" 01-a implement round=1 agent=x)" "append"
  [ ! -e "$d/.ledger.lock" ] || fail "lock left after append"
}

test_lock_timeout_keeps_existing_lock() {
  local d err rc=0 start elapsed
  d=$(new_run)
  mkdir "$d/.ledger.lock"
  start=$(date +%s)
  err=$("$SCRIPTS/ledger" "$d" 01-a implement round=1 agent=x 2>&1 >/dev/null) || rc=$?
  elapsed=$(($(date +%s) - start))
  assert_eq 2 "$rc" "exit when lock is held"
  assert_contains "$err" "$d/.ledger.lock"
  [ "$elapsed" -ge 25 ] || fail "gave up after only ${elapsed}s"
  [ "$elapsed" -le 60 ] || fail "waited ${elapsed}s, not bounded"
  [ -d "$d/.ledger.lock" ] || fail "pre-existing lock was removed"
  [ ! -s "$d/ledger.md" ] || fail "line appended without the lock"
}

run_tests
