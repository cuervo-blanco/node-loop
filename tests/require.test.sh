#!/usr/bin/env bash
# Tests for scripts/require: the rounds, concurrency, elapsed and council gates at their boundaries.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# new_run [policy-text]: print a run dir with an empty ledger; with an argument, also a policy snapshot named in meta.env.
new_run() {
  local d
  d=$(new_tmp)
  : >"$d/ledger.md"
  : >"$d/meta.env"
  if [ "$#" -gt 0 ]; then
    printf '%s' "$1" >"$d/policy.md"
    printf 'POLICY=%s\n' "$d/policy.md" >"$d/meta.env"
  fi
  printf '%s\n' "$d"
}

# ago <minutes>: ISO timestamp that many minutes in the past (date flags are fine in tests, never in require).
ago() {
  local epoch ts
  epoch=$(($(date -u +%s) - $1 * 60))
  ts=$(date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null) || ts=$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ)
  printf '%s\n' "$ts"
}

# put <run-dir> <ts> <subject> <event> [k=v...]: hand-write a ledger line.
put() {
  local d=$1 ts=$2
  shift 2
  printf '%s %s\n' "$ts" "$*" >>"$d/ledger.md"
}

# run_require <args...>: set OUT (stdout) and RC; never fails the caller.
run_require() {
  RC=0
  OUT=$("$SCRIPTS/require" "$@" 2>"$ERR_FILE") || RC=$?
  ERR=$(cat "$ERR_FILE")
}
ERR_FILE=$(new_tmp)/err

test_rounds_default_boundary() {
  local d
  d=$(new_run)
  run_require "$d" 01-a implement round=4 agent=x
  assert_eq 0 "$RC" "round 4"
  assert_eq "" "$OUT" "stdout"
  run_require "$d" 01-a implement round=5 agent=x
  assert_eq 1 "$RC" "round 5"
  assert_eq "limit rounds: round 5 exceeds Rounds=4" "$OUT" "reason"
}

test_rounds_oversized_integer_refused() {
  local d
  d=$(new_run)
  run_require "$d" 01-a implement round=99999999999999999999 agent=x
  assert_eq 1 "$RC" "oversized round"
  assert_contains "$OUT" "limit rounds:"
  run_require "$d" 01-a implement round=0000000000000000000004 agent=x
  assert_eq 0 "$RC" "zero-padded round 4"
}

test_rounds_configured() {
  local d
  d=$(new_run $'## Rounds\n\n2\n')
  run_require "$d" 01-a implement round=2 agent=x
  assert_eq 0 "$RC" "round 2"
  run_require "$d" 01-a implement round=3 agent=x
  assert_eq 1 "$RC" "round 3"
  assert_contains "$OUT" "Rounds=2"
}

test_concurrency_gate() {
  local d t
  d=$(new_run $'## Concurrency\n\n1\n')
  t=$(ago 1)
  put "$d" "$t" 01-a implement round=1 agent=x
  run_require "$d" 02-b implement round=1 agent=x
  assert_eq 1 "$RC" "first at implement"
  assert_eq "limit concurrency: 1 plan nodes in flight (Concurrency=1)" "$OUT" "reason"
  put "$d" "$t" 01-a depth level=standard min=standard reviewers=1
  put "$d" "$t" 01-a review round=1
  run_require "$d" 02-b implement round=1 agent=x
  assert_eq 1 "$RC" "first at review (depth ignored)"
  put "$d" "$t" 01-a fail round=1 blockers=1 majors=0
  run_require "$d" 02-b implement round=1 agent=x
  assert_eq 0 "$RC" "first at fail"
  put "$d" "$t" 01-a implement round=2 agent=x
  put "$d" "$t" 01-a review round=2
  put "$d" "$t" 01-a pass round=2
  run_require "$d" 02-b implement round=1 agent=x
  assert_eq 0 "$RC" "first at pass"
  put "$d" "$t" 03-c implement round=1 agent=x
  put "$d" "$t" 03-c blocked round=1
  run_require "$d" 02-b implement round=1 agent=x
  assert_eq 0 "$RC" "other at blocked"
}

test_concurrency_same_node_relogged() {
  local d
  d=$(new_run $'## Concurrency\n\n1\n')
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "own re-logged implement"
}

test_elapsed_implement_review_scout_plan() {
  local d ev
  d=$(new_run $'## Elapsed\n\n10\n')
  put "$d" "$(ago 9)" run start branch=b base=main
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 0 "$RC" "9 minutes implement"
  for ev in "01-a review round=1" "scout start n=1" "plan start"; do
    # shellcheck disable=SC2086
    run_require "$d" $ev
    assert_eq 0 "$RC" "9 minutes: $ev"
  done
  d=$(new_run $'## Elapsed\n\n10\n')
  put "$d" "$(ago 11)" run start branch=b base=main
  for ev in "01-a implement round=1 agent=x" "01-a review round=1" "scout start n=1" "plan start"; do
    # shellcheck disable=SC2086
    run_require "$d" $ev
    assert_eq 1 "$RC" "11 minutes: $ev"
    assert_contains "$OUT" "limit elapsed: 11 minutes since "
    assert_contains "$OUT" "(Elapsed=10)"
  done
  put "$d" "$(ago 0)" run resume
  for ev in "01-a implement round=1 agent=x" "01-a review round=1" "scout start n=1" "plan start"; do
    # shellcheck disable=SC2086
    run_require "$d" $ev
    assert_eq 0 "$RC" "after resume: $ev"
  done
}

test_no_run_start_no_elapsed_gate() {
  local d
  d=$(new_run $'## Elapsed\n\n1\n')
  run_require "$d" 01-a review round=1
  assert_eq 0 "$RC" "no run start"
}

test_council_third_refused() {
  local d
  d=$(new_run)
  run_require "$d" council start
  assert_eq 0 "$RC" "no council yet"
  put "$d" "$(ago 1)" council done verdict=clean blockers=0
  run_require "$d" council start
  assert_eq 0 "$RC" "one council done"
  put "$d" "$(ago 1)" council done verdict=fix blockers=1
  run_require "$d" council start
  assert_eq 1 "$RC" "two council done"
  assert_eq "limit councils: 2 council runs done" "$OUT" "reason"
}

test_ungated_events_skip_policy() {
  local d
  d=$(new_run)
  printf 'POLICY=%s/missing.md\n' "$d" >"$d/meta.env"
  run_require "$d" 01-a queued wave=1 deps=none
  assert_eq 0 "$RC" "queued"
  assert_eq "" "$OUT$ERR" "silent"
  run_require "$d" 01-a pass round=1
  assert_eq 0 "$RC" "pass is not gated here"
}

test_invalid_policy_exits_2() {
  local d
  d=$(new_run $'## Rounds\n\nmany\n')
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 2 "$RC" "invalid snapshot"
}

test_usage_errors() {
  local d
  d=$(new_run)
  run_require "$d" 01-a
  assert_eq 2 "$RC" "too few args"
  run_require "$d/nope" 01-a implement round=1
  assert_eq 2 "$RC" "missing run dir"
  run_require "$d" 01-a implement agent=x
  assert_eq 2 "$RC" "implement without round"
}

run_tests
