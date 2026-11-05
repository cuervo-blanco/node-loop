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

# rounds_to <run-dir> <n>: hand-write implement/review/fail for rounds 1..n.
rounds_to() {
  local d=$1 n=$2 k t
  t=$(ago 1)
  for k in $(seq 1 "$n"); do
    put "$d" "$t" 01-a implement round="$k" agent=x
    put "$d" "$t" 01-a review round="$k"
    put "$d" "$t" 01-a fail round="$k" blockers=1 majors=0
  done
}

test_rounds_default_boundary() {
  local d
  d=$(new_run)
  rounds_to "$d" 3
  run_require "$d" 01-a implement round=4 agent=x
  assert_eq 0 "$RC" "round 4"
  assert_eq "" "$OUT" "stdout"
  run_require "$d" 01-a implement round=5 agent=x
  assert_eq 1 "$RC" "round 5"
  assert_contains "$OUT" "limit rounds: round 5 exceeds Rounds=4"
}

test_rounds_oversized_integer_refused() {
  local d
  d=$(new_run)
  run_require "$d" 01-a implement round=99999999999999999999 agent=x
  assert_eq 1 "$RC" "oversized round"
  assert_contains "$OUT" "limit rounds:"
  rounds_to "$d" 3
  run_require "$d" 01-a implement round=0000000000000000000004 agent=x
  assert_eq 0 "$RC" "zero-padded round 4"
}

test_rounds_configured() {
  local d
  d=$(new_run $'## Rounds\n\n2\n')
  rounds_to "$d" 1
  run_require "$d" 01-a implement round=2 agent=x
  assert_eq 0 "$RC" "round 2"
  run_require "$d" 01-a implement round=3 agent=x
  assert_eq 1 "$RC" "round 3"
  assert_contains "$OUT" "Rounds=2"
}

test_implement_round_order() {
  local d
  d=$(new_run $'## Rounds\n\n2\n')
  run_require "$d" 01-a implement round=2 agent=x
  assert_eq 1 "$RC" "first implement round 2"
  assert_eq "round order: implement round=2 is not the next round 1" "$OUT" "first reason"
  run_require "$d" 01-a implement round=0 agent=x
  assert_eq 1 "$RC" "round 0"
  assert_contains "$OUT" "round order:"
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 0 "$RC" "first implement round 1"
  rounds_to "$d" 2
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "round 1 after fail round 2"
  assert_contains "$OUT" "round order: implement round=1 is not the next round 3"
  run_require "$d" 01-a implement round=2 agent=x
  assert_eq 1 "$RC" "round 2 after fail round 2"
  assert_contains "$OUT" "round order:"
  run_require "$d" 01-a implement round=3 agent=x
  assert_eq 1 "$RC" "round 3"
  assert_contains "$OUT" "limit rounds:"
  # Rounds=1: a retry after the only round failed is refused.
  d=$(new_run $'## Rounds\n\n1\n')
  rounds_to "$d" 1
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "Rounds=1 retry"
  assert_contains "$OUT" "round order:"
  # blocked also moves to the next round.
  d=$(new_run)
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  put "$d" "$(ago 1)" 01-a blocked round=1
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "after blocked"
  run_require "$d" 01-a implement round=2 agent=x
  assert_eq 0 "$RC" "next round after blocked"
  # Same round only after a `run resume` following the last implement; depth and escalate are ignored.
  d=$(new_run)
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 1 "$RC" "same round at implement, no resume"
  put "$d" "$(ago 1)" run resume
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "re-dispatch at implement after resume"
  run_require "$d" 01-a implement round=2 agent=y
  assert_eq 1 "$RC" "skip ahead at implement"
  put "$d" "$(ago 1)" 01-a depth level=standard min=standard reviewers=1
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "re-dispatch at implement past depth"
}

test_implement_after_review_is_next_round() {
  local d
  d=$(new_run $'## Rounds\n\n1\n')
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  put "$d" "$(ago 1)" run resume
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "re-dispatch at implement after a resume"
  put "$d" "$(ago 1)" 01-a review round=1
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 1 "$RC" "same round after review"
  assert_contains "$OUT" "round order:"
  run_require "$d" 01-a implement round=2 agent=y
  assert_eq 1 "$RC" "round 2 after review"
  assert_contains "$OUT" "limit rounds:"
}

test_redispatch_needs_resume() {
  local d
  d=$(new_run $'## Rounds\n\n1\n')
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 1 "$RC" "same round without a resume"
  assert_contains "$OUT" "round order: implement round=1 is not the next round 2"
  run_require "$d" 01-a implement round=2 agent=y
  assert_eq 1 "$RC" "next round without a resume"
  assert_contains "$OUT" "limit rounds:"
  put "$d" "$(ago 1)" run resume
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "same round after a resume"
  put "$d" "$(ago 1)" 01-a implement round=1 agent=y
  run_require "$d" 01-a implement round=1 agent=z
  assert_eq 1 "$RC" "same round again, no new resume"
  assert_contains "$OUT" "round order:"
}

test_redispatch_bounded_through_ledger() {
  local d i
  d=$(new_run $'## Rounds\n\n1\n')
  for i in 1 2 3 4 5; do
    RC=0
    "$SCRIPTS/ledger" "$d" 01-a implement round=1 agent=x 2>"$ERR_FILE" || RC=$?
  done
  assert_eq 1 "$RC" "fifth call refused"
  assert_eq 1 "$(grep -c ' 01-a implement' "$d/ledger.md")" "one implement line"
}

test_second_run_start_refused() {
  local d
  d=$(new_run $'## Elapsed\n\n10\n')
  run_require "$d" run start branch=b base=main
  assert_eq 0 "$RC" "run start in empty ledger"
  put "$d" "$(ago 11)" run start branch=b base=main
  run_require "$d" run start branch=b base=main
  assert_eq 1 "$RC" "second run start"
  assert_contains "$OUT" "run already started"
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "implement after elapsed"
  assert_contains "$OUT" "limit elapsed"
}

test_pass_round_must_be_current() {
  local d
  d=$(pass_run)
  rounds_to "$d" 1
  put "$d" "$(ago 1)" 01-a implement round=2 agent=x
  put "$d" "$(ago 1)" 01-a review round=2
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  printf '{"verdict":"fail","scope":{"creep":[],"shrink":[]},"findings":[{"severity":"blocker","text":"x"}]}\n' >"$d/reviews/01-a-r2.json"
  RC=0
  "$SCRIPTS/ledger" "$d" 01-a pass round=1 2>"$ERR_FILE" || RC=$?
  assert_eq 1 "$RC" "stale pass refused"
  assert_contains "$(cat "$ERR_FILE")" "round order: pass round=1 is not the current round 2"
  assert_not_contains "$(cat "$d/ledger.md")" " 01-a pass"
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
  put "$d" "$(ago 1)" run resume
  run_require "$d" 01-a implement round=1 agent=y
  assert_eq 0 "$RC" "own re-logged implement after a resume"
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
  put "$d" "$(ago 0)" run incomplete reason=elapsed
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

test_council_start_elapsed() {
  local d
  d=$(new_run $'## Elapsed\n\n1\n')
  put "$d" 2026-01-01T00:00:00Z run start branch=b base=main
  run_require "$d" council start
  assert_eq 1 "$RC" "council start after elapsed"
  assert_contains "$OUT" "limit elapsed"
}

test_councils_limit_configured() {
  local d
  d=$(new_run $'## Councils\n\n3\n')
  put "$d" "$(ago 1)" council done verdict=clean blockers=0
  put "$d" "$(ago 1)" council done verdict=fix blockers=1
  run_require "$d" council start
  assert_eq 0 "$RC" "two done"
  put "$d" "$(ago 1)" council done verdict=fix blockers=1
  run_require "$d" council start
  assert_eq 1 "$RC" "three done"
  assert_eq "limit councils: 3 council runs done" "$OUT" "reason"
}

test_resume_without_incomplete_keeps_clock() {
  local d
  d=$(new_run $'## Elapsed\n\n10\n')
  put "$d" "$(ago 11)" run start branch=b base=main
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "elapsed"
  put "$d" "$(ago 0)" run resume
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 1 "$RC" "resume after crash keeps the clock"
  assert_contains "$OUT" "limit elapsed"
  put "$d" "$(ago 0)" run incomplete reason=elapsed
  put "$d" "$(ago 0)" run resume
  run_require "$d" 01-a implement round=1 agent=x
  assert_eq 0 "$RC" "resume after incomplete resets the clock"
}

test_ungated_events_skip_policy() {
  local d
  d=$(new_run)
  printf 'POLICY=%s/missing.md\n' "$d" >"$d/meta.env"
  run_require "$d" 01-a queued wave=1 deps=none
  assert_eq 0 "$RC" "queued"
  assert_eq "" "$OUT$ERR" "silent"
  run_require "$d" 01-a merged commits=1
  assert_eq 0 "$RC" "merged is not gated"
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

# pass_run: print a run dir holding plan node 01-a at level standard.
pass_run() {
  local d
  d=$(new_run)
  mkdir "$d/nodes" "$d/reviews"
  printf '# 01-a: x\n\n## Review\n\nstandard\n' >"$d/nodes/01-a.md"
  printf '%s\n' "$d"
}

test_pass_routed_to_complete() {
  local d
  d=$(pass_run)
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  put "$d" "$(ago 1)" 09-z implement round=1 agent=x
  run_require "$d" 01-a pass round=1
  assert_eq 1 "$RC" "no verdict file"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json missing" "$OUT" "reason"
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_require "$d" 01-a pass round=1
  assert_eq 0 "$RC" "passing verdict"
  assert_eq "" "$OUT" "stdout"
  run_require "$d" 01-a pass
  assert_eq 2 "$RC" "pass without round"
  run_require "$d" 09-z pass round=1
  assert_eq 2 "$RC" "missing plan node file"
}

test_ledger_refuses_pass_until_verdicts_pass() {
  local d before
  d=$(pass_run)
  put "$d" "$(ago 1)" 01-a implement round=1 agent=x
  put "$d" "$(ago 1)" 01-a review round=1
  before=$(cat "$d/ledger.md")
  RC=0
  "$SCRIPTS/ledger" "$d" 01-a pass round=1 2>"$ERR_FILE" || RC=$?
  assert_eq 1 "$RC" "refused"
  assert_contains "$(cat "$ERR_FILE")" "ledger: refused: unmet: 01-a round 1: reviews/01-a-r1.json missing" "refusal line"
  assert_eq "$before" "$(cat "$d/ledger.md")" "nothing appended"
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  "$SCRIPTS/ledger" "$d" 01-a pass round=1
  assert_eq 1 "$(grep -c ' 01-a pass round=1' "$d/ledger.md")" "appended once"
}

test_run_done_routed_to_complete() {
  local d repo base
  d=$(pass_run)
  repo=$(make_repo)
  base=$(git -C "$repo" rev-parse HEAD)
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=main\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  run_require "$d" run done
  assert_eq 1 "$RC" "unmet"
  assert_contains "$OUT" "unmet: plan not approved"
  RC=0
  "$SCRIPTS/ledger" "$d" run done 2>"$ERR_FILE" || RC=$?
  assert_eq 1 "$RC" "ledger refused"
  assert_contains "$(cat "$ERR_FILE")" "ledger: refused: unmet: plan not approved" "refusal line"
  assert_eq "" "$(cat "$d/ledger.md")" "nothing appended"
  run_require "$d" council done verdict=clean blockers=0
  assert_eq 0 "$RC" "council done is not gated"
}

run_tests
