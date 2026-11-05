#!/usr/bin/env bash
# Tests for scripts/complete: the pass gate recomputes every verdict file of a round.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PASS_JSON='{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}'

# new_run <review-section-body>: print a run dir with plan node 01-a whose `## Review` holds the argument.
new_run() {
  local d
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  : >"$d/meta.env"
  : >"$d/ledger.md"
  printf '# 01-a: x\n\n## Review\n\n%s\n' "$1" >"$d/nodes/01-a.md"
  printf '%s\n' "$d"
}

# run_complete <args...>: set OUT (stdout), ERR and RC; never fails the caller.
run_complete() {
  RC=0
  OUT=$("$SCRIPTS/complete" "$@" 2>"$ERR_FILE") || RC=$?
  ERR=$(cat "$ERR_FILE")
}
ERR_FILE=$(new_tmp)/err

SPECIALIST_REVIEW=$'specialist\n- data: parsing'

test_passing_primary_at_standard() {
  local d
  d=$(new_run standard)
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 0 "$RC" "exit"
  assert_eq "" "$OUT" "stdout"
}

test_missing_primary() {
  local d
  d=$(new_run standard)
  run_complete pass "$d" 01-a 2
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 2: reviews/01-a-r2.json missing" "$OUT" "reason"
}

test_missing_focus_file() {
  local d
  d=$(new_run "$SPECIALIST_REVIEW")
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1-f1.json missing" "$OUT" "reason"
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1-f1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 0 "$RC" "with focus file"
}

test_pass_verdict_with_major_fails() {
  local d
  d=$(new_run standard)
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[{"severity":"major","claim":"x"}]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json fails (0 blockers, 1 majors)" "$OUT" "reason"
}

test_blocker_and_major_counts() {
  local d
  d=$(new_run standard)
  printf '{"findings":[{"severity":"blocker"},{"severity":"blocker"},{"severity":"major"},{"severity":"minor"}],"scope":{"creep":[],"shrink":[]}}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json fails (2 blockers, 1 majors)" "$OUT" "reason"
}

test_nonempty_creep() {
  local d
  d=$(new_run standard)
  printf '{"verdict":"pass","scope":{"creep":["extra file"],"shrink":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json fails (0 blockers, 0 majors, creep)" "$OUT" "reason"
}

test_nonempty_shrink() {
  local d
  d=$(new_run standard)
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":["no test"]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json fails (0 blockers, 0 majors, shrink)" "$OUT" "reason"
}

test_pretty_printed_json() {
  local d
  d=$(new_run standard)
  cat >"$d/reviews/01-a-r1.json" <<'EOF'
{
  "verdict": "pass",
  "findings": [],
  "scope": {
    "creep": [
    ],
    "shrink": [ ]
  }
}
EOF
  run_complete pass "$d" 01-a 1
  assert_eq 0 "$RC" "empty arrays across lines"
  cat >"$d/reviews/01-a-r1.json" <<'EOF'
{
  "verdict": "pass",
  "findings": [
    {
      "severity": "major",
      "claim": "x"
    }
  ],
  "scope": {
    "creep": [
      "a",
      "b"
    ],
    "shrink": []
  }
}
EOF
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "pretty failing"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json fails (0 blockers, 1 majors, creep)" "$OUT" "reason"
}

test_escaped_quoted_text_does_not_count() {
  local d
  d=$(new_run standard)
  printf '%s\n' '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[{"severity":"minor","claim":"saw \"severity\": \"blocker\" and \"creep\": [\"x\"] in the log"}]}' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 0 "$RC" "exit"
  assert_eq "" "$OUT" "stdout"
}

test_file_without_scope_is_not_a_verdict() {
  local d
  d=$(new_run standard)
  printf '{"verdict":"pass","findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json is not a reviewer verdict" "$OUT" "reason"
  printf '{"verdict":"pass","scope":{"creep":[]}}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json is not a reviewer verdict" "$OUT" "missing shrink"
}

test_top_level_creep_shrink_without_scope_is_not_a_verdict() {
  local d
  d=$(new_run standard)
  printf '{"verdict":"pass","creep":[],"shrink":[],"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json is not a reviewer verdict" "$OUT" "top-level arrays"
  printf '{"creep":[],"shrink":[],"scope":{"creep":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  run_complete pass "$d" 01-a 1
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1.json is not a reviewer verdict" "$OUT" "scope lacks shrink"
}

test_every_problem_listed() {
  local d
  d=$(new_run $'specialist\n- a\n- b')
  printf '{"scope":{"creep":[],"shrink":["x"]}}\n' >"$d/reviews/01-a-r1.json"
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1-f1.json"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "reviews/01-a-r1.json fails (0 blockers, 0 majors, shrink)" "primary"
  assert_contains "$OUT" "reviews/01-a-r1-f2.json missing" "second focus"
  assert_not_contains "$OUT" "f1.json" "first focus passes"
}

test_policy_review_failure_is_unmet() {
  local d
  d=$(new_run standard)
  printf '# 01-a: x\n\n## Review\n\nstandard\n- stray focus\n' >"$d/nodes/01-a.md"
  run_complete pass "$d" 01-a 1
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: 01-a: policy review failed: " "reason"
}

test_input_errors_exit_2() {
  local d
  d=$(new_run standard)
  run_complete pass "$d" bad_id 1
  assert_eq 2 "$RC" "bad id"
  run_complete pass "$d" 02-none 1
  assert_eq 2 "$RC" "missing plan node file"
  run_complete pass "$d/nope" 01-a 1
  assert_eq 2 "$RC" "missing run dir"
  run_complete pass "$d" 01-a x
  assert_eq 2 "$RC" "bad round"
  run_complete pass "$d" 01-a
  assert_eq 2 "$RC" "too few args"
  run_complete done "$d"
  assert_eq 2 "$RC" "unknown subcommand"
  run_complete
  assert_eq 2 "$RC" "no args"
}

run_tests
