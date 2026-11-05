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
  run_complete bogus "$d"
  assert_eq 2 "$RC" "unknown subcommand"
  run_complete
  assert_eq 2 "$RC" "no args"
}

# --- done gate: a real repo and run dir ---

TS=2026-01-01T00:00:00Z

# put <run-dir> <subject> <event> [k=v...]: hand-write a ledger line.
put() {
  local d=$1
  shift
  printf '%s %s\n' "$TS" "$*" >>"$d/ledger.md"
}

# drop <run-dir> <regex>: remove ledger lines matching the extended regex.
drop() {
  { grep -vE "$2" "$1/ledger.md" || true; } >"$1/ledger.tmp"
  mv "$1/ledger.tmp" "$1/ledger.md"
}

# head_of <run-dir>: the full sha of RUN_BRANCH.
head_of() {
  git -C "$(sed -n 's/^REPO=//p' "$1/meta.env")" rev-parse run
}

# log_entry <run-dir> <sha> <command> <exit>: append one entry, in the format `finish` writes, to checks/<sha>.md.
log_entry() {
  mkdir -p "$1/checks"
  [ -f "$1/checks/$2.md" ] || printf '# Checks at %s\n' "$2" >"$1/checks/$2.md"
  printf '\n## brief\n\n$ %s\nexit %s\n\n    output\n' "$3" "$4" >>"$1/checks/$2.md"
}

# checks_at <run-dir> [failed]: replace every `run checks` line by one for the current RUN_BRANCH HEAD, and
# write a log of the brief's `true` command at that sha.
checks_at() {
  local sha
  sha=$(head_of "$1")
  drop "$1" ' run checks '
  put "$1" run checks "sha=$sha" "failed=${2:-0}"
  rm -f "$1/checks/$sha.md"
  log_entry "$1" "$sha" true 0
}

# done_run <review-body> [landing-content]: a run dir whose plan node 01-a is merged by one landing commit on branch `run`.
# The reviewed range (branch `work`) holds the content "one"; the landing commit holds the second argument (default "one").
# The ledger is complete: plan approved, pass, merged, council skipped, run checks at HEAD.
done_run() {
  local repo d base work content=${2:-one}
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q -b work
  printf 'one\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  git -C "$repo" commit -q -m wip
  work=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q -b run "$base"
  printf '%s\n' "$content" >"$repo/a.txt"
  git -C "$repo" add a.txt
  git -C "$repo" commit -q -m "01-a: goal"
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=run\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  printf '# 01-a: x\n\n## Review\n\n%s\n' "$1" >"$d/nodes/01-a.md"
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$d/brief.md"
  printf '# Review package\n\n- Round: 1\n- Range: main..work (%s..%s)\n' "$base" "$work" >"$d/reviews/01-a-r1.md"
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1.json"
  printf '%s\n' "$PASS_JSON" >"$d/reviews/01-a-r1-f1.json"
  : >"$d/ledger.md"
  put "$d" plan approved
  put "$d" 01-a queued wave=1 deps=none
  put "$d" 01-a implement round=1 agent=x
  put "$d" 01-a review round=1
  put "$d" 01-a pass round=1
  put "$d" 01-a merged commits=1
  put "$d" council skipped -- standard
  checks_at "$d"
  printf '%s\n' "$d"
}

test_done_hand_written_checks_line_refused() {
  local repo d base ledger_err
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=main\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  printf '# Brief\n\n## Checks\n\n- `false`\n' >"$d/brief.md"
  : >"$d/ledger.md"
  "$SCRIPTS/ledger" "$d" plan approved
  "$SCRIPTS/ledger" "$d" council skipped -- no code
  "$SCRIPTS/ledger" "$d" run checks "sha=$base" failed=0
  ledger_err=$(new_tmp)/err
  RC=0
  "$SCRIPTS/ledger" "$d" run done 2>"$ledger_err" || RC=$?
  assert_eq 1 "$RC" "exit"
  assert_contains "$(cat "$ledger_err")" "ledger: refused: unmet: required checks have not passed"
  assert_not_contains "$(cat "$d/ledger.md")" " run done"
}

test_done_checks_log_incomplete() {
  local d sha
  d=$(done_run standard)
  sha=$(head_of "$d")
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `echo two`\n\n## Review\n\nstandard\n' >"$d/nodes/01-a.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "command missing from the log"
  assert_eq "unmet: required checks have not passed at ${sha:0:7}" "$OUT" "missing"
  log_entry "$d" "$sha" "echo two" 1
  run_complete done "$d"
  assert_eq 1 "$RC" "non-zero exit"
  assert_eq "unmet: required checks have not passed at ${sha:0:7}" "$OUT" "non-zero"
  : >"$d/checks/$sha.md"
  log_entry "$d" "$sha" true 0
  log_entry "$d" "$sha" "echo two" 0
  run_complete done "$d"
  assert_eq 0 "$RC" "complete log"
  assert_eq "" "$OUT" "complete log"
  printf '\n    $ echo three\n    exit 0\n' >>"$d/checks/$sha.md"
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `echo three`\n\n## Review\n\nstandard\n' >"$d/nodes/01-a.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "entry inside command output does not count"
}

test_done_fully_valid_run_is_met() {
  local d
  d=$(done_run standard)
  run_complete done "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "" "$OUT" "stdout"
}

test_done_plan_not_approved() {
  local d
  d=$(done_run standard)
  drop "$d" ' plan approved'
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: plan not approved" "$OUT" "stdout"
}

test_done_revised_needs_approval() {
  local d
  d=$(done_run standard)
  put "$d" plan revised -- change request
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: plan revised but not approved again" "$OUT" "stdout"
  put "$d" plan approved
  run_complete done "$d"
  assert_eq 0 "$RC" "exit after approval"
  assert_eq "" "$OUT" "stdout after approval"
}

test_done_plan_node_not_merged() {
  local d
  d=$(done_run standard)
  put "$d" 01-a blocked round=1
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a not integrated (last event: blocked)" "$OUT" "stdout"
  d=$(done_run standard)
  : >"$d/ledger.md"
  put "$d" plan approved
  put "$d" council skipped -- standard
  checks_at "$d"
  run_complete done "$d"
  assert_contains "$OUT" "unmet: 01-a not integrated (last event: none)"
}

test_done_depth_and_escalate_do_not_hide_merged() {
  local d
  d=$(done_run standard)
  put "$d" 01-a depth level=standard min=standard reviewers=1
  run_complete done "$d"
  assert_eq 0 "$RC" "exit"
}

test_done_unlabelled_commit() {
  local d repo short
  d=$(done_run standard)
  repo=$(sed -n 's/^REPO=//p' "$d/meta.env")
  printf 'x\n' >"$repo/stray.txt"
  git -C "$repo" add stray.txt
  git -C "$repo" commit -q -m "stray"
  short=$(git -C "$repo" rev-parse --short=7 HEAD)
  checks_at "$d"
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: commit $short is not a plan node landing: stray" "$OUT" "stdout"
}

test_done_commit_count_must_match_merged_lines() {
  local d
  d=$(done_run standard)
  put "$d" 01-a merged commits=1
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: 01-a: 1 landing commits for 2 merged lines"
}

test_done_landed_diff_differs_from_reviewed_range() {
  local d short
  d=$(done_run standard two)
  short=$(git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" rev-parse --short=7 run)
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a: landed commit $short differs from the range reviewed in round 1" "$OUT" "stdout"
}

test_done_missing_package_or_pass() {
  local d short
  d=$(done_run standard)
  short=$(git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" rev-parse --short=7 run)
  rm "$d/reviews/01-a-r1.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "missing package"
  assert_contains "$OUT" "unmet: 01-a: landed commit $short differs from the range reviewed in round 1"
  d=$(done_run standard)
  drop "$d" ' 01-a pass '
  run_complete done "$d"
  assert_eq 1 "$RC" "no pass"
  assert_eq "unmet: 01-a: merged without a pass" "$OUT" "stdout"
}

test_done_merged_id_without_plan_node_file() {
  local d
  d=$(done_run standard)
  rm "$d/nodes/01-a.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a: plan node file missing" "$OUT" "stdout"
}

test_done_escalated_focus_without_verdict() {
  local d
  d=$(done_run standard)
  put "$d" 01-a escalate round=1 level=specialist -- data
  rm "$d/reviews/01-a-r1-f1.json"
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a round 1: reviews/01-a-r1-f1.json missing" "$OUT" "stdout"
}

test_done_council_required_but_skipped() {
  local d
  d=$(done_run $'council\n- scope')
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: council required but skipped" "$OUT" "stdout"
}

test_done_council_verdicts() {
  local d
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=fix blockers=1
  run_complete done "$d"
  assert_eq 1 "$RC" "fix"
  assert_eq "unmet: council verdict fix with 1 blockers" "$OUT" "stdout"
  put "$d" council done verdict=clean blockers=0
  verdict_md "$d" clean "nit, [1], a.sh:3, fine"
  run_complete done "$d"
  assert_eq 0 "$RC" "clean last"
  assert_eq "" "$OUT" "stdout"
  d=$(done_run standard)
  drop "$d" ' council '
  put "$d" council done verdict=fix blockers=2
  run_complete done "$d"
  assert_eq "unmet: council verdict fix with 2 blockers" "$OUT" "fix under skip policy"
}

test_done_fix_then_skipped_unmet() {
  local d
  d=$(done_run standard)
  drop "$d" ' council '
  put "$d" council done verdict=fix blockers=2
  put "$d" council skipped -- later
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: council verdict fix with 2 blockers" "$OUT" "fix then skipped"
}

test_done_plan_revision_drops_queued() {
  local d
  d=$(done_run standard)
  : >"$d/ledger.md"
  put "$d" plan approved
  put "$d" 01-a queued wave=1 deps=none
  put "$d" 02-b queued wave=1 deps=none
  put "$d" 01-a implement round=1 agent=x
  put "$d" 01-a review round=1
  put "$d" 01-a pass round=1
  put "$d" 01-a merged commits=1
  put "$d" council skipped -- standard
  checks_at "$d"
  run_complete done "$d"
  assert_contains "$OUT" "unmet: 02-b not integrated (last event: queued)"
  put "$d" plan revised -- drop 02-b
  put "$d" plan approved
  checks_at "$d"
  run_complete done "$d"
  assert_eq 0 "$RC" "exit after revision"
  assert_not_contains "$OUT" "02-b"
  put "$d" 02-b queued wave=1 deps=none
  run_complete done "$d"
  assert_contains "$OUT" "unmet: 02-b not integrated (last event: queued)"
}

test_done_no_council_decision_after_last_merge() {
  local d
  d=$(done_run standard)
  drop "$d" ' council '
  run_complete done "$d"
  assert_eq 1 "$RC" "none"
  assert_eq "unmet: no council decision after the last merge" "$OUT" "stdout"
  d=$(done_run standard)
  drop "$d" ' council '
  drop "$d" ' 01-a merged '
  put "$d" council skipped -- early
  put "$d" 01-a merged commits=1
  checks_at "$d"
  run_complete done "$d"
  assert_eq "unmet: no council decision after the last merge" "$OUT" "decision before merge"
}

test_done_policy_council_failure() {
  local d
  d=$(done_run $'specialist\n- a')
  printf '# 01-a: x\n\n## Review\n\nspecialist\n' >"$d/nodes/01-a.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: policy council failed"
}

test_done_checks_failed_or_stale() {
  local d short
  d=$(done_run standard)
  short=$(git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" rev-parse --short=7 run)
  checks_at "$d" 1
  run_complete done "$d"
  assert_eq 1 "$RC" "failed=1"
  assert_eq "unmet: required checks have not passed at $short" "$OUT" "failed"
  drop "$d" ' run checks '
  put "$d" run checks "sha=$(sed -n 's/^BASE_SHA=//p' "$d/meta.env")" failed=0
  run_complete done "$d"
  assert_eq "unmet: required checks have not passed at $short" "$OUT" "older sha"
  drop "$d" ' run checks '
  run_complete done "$d"
  assert_eq "unmet: required checks have not passed at $short" "$OUT" "no checks line"
}

test_done_checks_before_last_merge_are_stale() {
  local d
  d=$(done_run standard)
  put "$d" 01-a merged commits=1
  # A second merged line follows the checks line, though the landing count is wrong too: only the checks message is asserted.
  run_complete done "$d"
  assert_contains "$OUT" "unmet: required checks have not passed at"
}

test_done_every_problem_listed() {
  local d
  d=$(done_run standard)
  drop "$d" ' plan approved'
  checks_at "$d" 1
  put "$d" 01-a blocked round=1
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "3" "$(printf '%s\n' "$OUT" | wc -l | tr -d '[:space:]')" "three lines"
}

test_done_zero_plan_nodes() {
  local repo d base
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=main\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  : >"$d/ledger.md"
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$d/brief.md"
  put "$d" plan approved
  put "$d" council skipped -- no code
  run_complete done "$d"
  assert_eq 1 "$RC" "no checks yet"
  assert_eq "unmet: required checks have not passed at ${base:0:7}" "$OUT" "stdout"
  put "$d" run checks "sha=$base" failed=0
  run_complete done "$d"
  assert_eq 1 "$RC" "checks line without a log"
  assert_eq "unmet: required checks have not passed at ${base:0:7}" "$OUT" "no log"
  log_entry "$d" "$base" true 0
  run_complete done "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "" "$OUT" "stdout"
}

test_done_zero_plan_nodes_must_be_at_base_sha() {
  local repo d base
  repo=$(make_repo)
  printf 'two\n' >"$repo/b.txt"
  git -C "$repo" add b.txt
  git -C "$repo" commit -q -m second
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" branch old HEAD^
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=old\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  : >"$d/ledger.md"
  put "$d" plan approved
  put "$d" council skipped -- no code
  put "$d" run checks "sha=$(git -C "$repo" rev-parse old)" failed=0
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$d/brief.md"
  log_entry "$d" "$(git -C "$repo" rev-parse old)" true 0
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: no plan nodes but old"
}

test_done_colored_diff_config_does_not_hide_a_difference() {
  local d short
  d=$(done_run standard two)
  short=$(git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" rev-parse --short=7 run)
  git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" config color.ui always
  git -C "$(sed -n 's/^REPO=//p' "$d/meta.env")" config diff.external /bin/true
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "unmet: 01-a: landed commit $short differs from the range reviewed in round 1" "$OUT" "stdout"
}

# gitlink_run <run-dir>: give the reviewed range and the landing commit different submodule revisions.
gitlink_run() {
  local d=$1 repo base work
  repo=$(sed -n 's/^REPO=//p' "$d/meta.env")
  base=$(sed -n 's/^BASE_SHA=//p' "$d/meta.env")
  git -C "$repo" checkout -q work
  git -C "$repo" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  git -C "$repo" commit -q -m wip2
  work=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q run
  git -C "$repo" update-index --add --cacheinfo 160000,2222222222222222222222222222222222222222,sub
  git -C "$repo" commit -q --amend -m "01-a: goal"
  printf '# Review package\n\n- Round: 1\n- Range: main..work (%s..%s)\n' "$base" "$work" >"$d/reviews/01-a-r1.md"
  checks_at "$d"
}

test_done_submodule_config_does_not_hide_a_gitlink_difference() {
  local d repo short
  d=$(done_run standard)
  repo=$(sed -n 's/^REPO=//p' "$d/meta.env")
  gitlink_run "$d"
  short=$(git -C "$repo" rev-parse --short=7 run)
  run_complete done "$d"
  assert_eq 1 "$RC" "default exit"
  assert_eq "unmet: 01-a: landed commit $short differs from the range reviewed in round 1" "$OUT" "default stdout"
  git -C "$repo" config diff.ignoreSubmodules all
  run_complete done "$d"
  assert_eq 1 "$RC" "ignoreSubmodules exit"
  assert_eq "unmet: 01-a: landed commit $short differs from the range reviewed in round 1" "$OUT" "ignoreSubmodules stdout"
  git -C "$repo" config --unset diff.ignoreSubmodules
  git -C "$repo" config diff.submodule log
  run_complete done "$d"
  assert_eq 1 "$RC" "submodule=log exit"
  assert_eq "unmet: 01-a: landed commit $short differs from the range reviewed in round 1" "$OUT" "submodule=log stdout"
}

# verdict_md <run-dir> <verdict-line> [verified-item...]: write council/verdict.md.
verdict_md() {
  local d=$1 v=$2 item
  shift 2
  mkdir -p "$d/council"
  {
    printf '# Council verdict\n\n## Verdict\n\n%s\n\n## Verified\n\n' "$v"
    for item in "$@"; do
      printf -- '- %s\n' "$item"
    done
  } >"$d/council/verdict.md"
}

test_done_council_recomputed_from_verdict_md() {
  local d
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=clean blockers=0
  run_complete done "$d"
  assert_eq 1 "$RC" "no verdict.md"
  assert_eq "unmet: council verdict.md missing" "$OUT" "no verdict.md"
  verdict_md "$d" clean "major, [1], a.sh:3, unresolved"
  run_complete done "$d"
  assert_eq 1 "$RC" "major item"
  assert_eq "unmet: council verdict.md lists unresolved blocker or major findings" "$OUT" "major item"
  verdict_md "$d" clean '**Blocker**: x'
  run_complete done "$d"
  assert_eq 1 "$RC" "decorated blocker item"
  verdict_md "$d" fix "nit, [1], a.sh:3, fine"
  run_complete done "$d"
  assert_eq 1 "$RC" "verdict line not clean"
  verdict_md "$d" clean "nit, [1], a.sh:3, fine"
  run_complete done "$d"
  assert_eq 0 "$RC" "clean with nits"
  assert_eq "" "$OUT" "clean with nits"
}

# verdict_raw <run-dir> <verified-line>: write a clean council/verdict.md whose ## Verified holds exactly that line.
verdict_raw() {
  mkdir -p "$1/council"
  printf '# Council verdict\n\n## Verdict\n\nclean\n\n## Verified\n\n%s\n' "$2" >"$1/council/verdict.md"
}

test_done_verdict_md_any_list_marker() {
  local d line
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=clean blockers=0
  for line in '* major [1] a.sh:3 x' '+ major [1] a.sh:3 x' '1. major [1] a.sh:3 x' '2) blocker [1] a.sh:3 x'; do
    verdict_raw "$d" "$line"
    run_complete done "$d"
    assert_eq 1 "$RC" "exit for $line"
    assert_eq "unmet: council verdict.md lists unresolved blocker or major findings" "$OUT" "stdout for $line"
  done
  verdict_raw "$d" '* nit [1] a.sh:3 x'
  run_complete done "$d"
  assert_eq 0 "$RC" "nit exit"
  assert_eq "" "$OUT" "nit stdout"
}

test_done_verdict_md_needs_verified_section() {
  local d
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=clean blockers=0
  mkdir -p "$d/council"
  printf '# Council verdict\n\n## Verdict\n\nclean\n' >"$d/council/verdict.md"
  run_complete done "$d"
  assert_eq 1 "$RC" "no heading exit"
  assert_eq "unmet: council verdict.md has no ## Verified section" "$OUT" "no heading stdout"
  printf '\n## Verified\n' >>"$d/council/verdict.md"
  run_complete done "$d"
  assert_eq 0 "$RC" "empty section exit"
  assert_eq "" "$OUT" "empty section stdout"
}

test_done_verdict_md_fails_closed() {
  local d line
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=clean blockers=0
  verdict_raw "$d" '- (blocker) a.sh:1 bad'
  run_complete done "$d"
  assert_eq 1 "$RC" "parenthesised blocker exit"
  assert_eq "unmet: council verdict.md lists unresolved blocker or major findings" "$OUT" "parenthesised blocker stdout"
  for line in '- severity: blocker a.sh:2' 'major: a.sh:3 x' '| major | a.sh:3 | x |'; do
    verdict_raw "$d" "$line"
    run_complete done "$d"
    assert_eq 1 "$RC" "exit for $line"
    assert_eq "unmet: council verdict.md has a ## Verified entry without a severity word" "$OUT" "stdout for $line"
  done
  verdict_raw "$d" 'None'
  run_complete done "$d"
  assert_eq 0 "$RC" "none exit"
  assert_eq "" "$OUT" "none stdout"
  verdict_raw "$d" $'- nit, [1], a.sh:3, x\n  continued on a second line'
  run_complete done "$d"
  assert_eq 0 "$RC" "continuation exit"
  assert_eq "" "$OUT" "continuation stdout"
  verdict_raw "$d" ''
  run_complete done "$d"
  assert_eq 0 "$RC" "empty section exit"
  assert_eq "" "$OUT" "empty section stdout"
}

test_done_verdict_md_large_clean() {
  local d i
  d=$(done_run $'council\n- scope')
  drop "$d" ' council '
  put "$d" council done verdict=clean blockers=0
  mkdir -p "$d/council"
  {
    printf '# Council verdict\n\n## Verdict\n\nclean\n\n## Verified\n\n- nit [1] a.sh:3 x\n\n## Rejected\n\n'
    for ((i = 0; i < 800; i++)); do printf -- '- rejected item number %s with padding text\n' "$i"; done
  } >"$d/council/verdict.md"
  run_complete done "$d"
  assert_eq 0 "$RC" "large clean exit"
  assert_eq "" "$OUT" "large clean stdout"
}

test_done_queued_plan_node_without_file() {
  local d
  d=$(done_run standard)
  rm "$d/nodes/01-a.md"
  : >"$d/ledger.md"
  put "$d" plan approved
  put "$d" 01-a queued wave=1 deps=none
  put "$d" 01-a implement round=1 agent=x
  put "$d" 01-a fail round=1
  put "$d" 01-a blocked round=1
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: 01-a not integrated (last event: blocked)"
  assert_contains "$OUT" "unmet: 01-a: plan node file missing"
}

test_done_whitespace_landing_differs() {
  local d repo base work short
  d=$(done_run standard)
  repo=$(sed -n 's/^REPO=//p' "$d/meta.env")
  base=$(sed -n 's/^BASE_SHA=//p' "$d/meta.env")
  git -C "$repo" checkout -q work
  printf 'if True:\n    print(1)\n' >"$repo/a.py"
  git -C "$repo" add a.py
  git -C "$repo" commit -q -m wip2
  work=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q run
  printf 'if True:\nprint(1)\n' >"$repo/a.py"
  git -C "$repo" add a.py
  git -C "$repo" commit -q --amend --no-edit
  printf '# Review package\n\n- Round: 1\n- Range: main..work (%s..%s)\n' "$base" "$work" >"$d/reviews/01-a-r1.md"
  checks_at "$d"
  short=$(git -C "$repo" rev-parse --short=7 run)
  run_complete done "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: 01-a: landed commit $short differs from the range reviewed in round 1"
}

test_done_unreadable_review_range_exits_2() {
  local d
  d=$(done_run standard)
  sed -i.bak 's/(\([0-9a-f]*\)\.\./(0000000000000000000000000000000000000000../' "$d/reviews/01-a-r1.md"
  run_complete done "$d"
  assert_eq 2 "$RC" "exit"
}

test_done_input_errors() {
  local d
  d=$(done_run standard)
  run_complete done "$d/nope"
  assert_eq 2 "$RC" "missing run dir"
  run_complete done
  assert_eq 2 "$RC" "no run dir"
  printf 'REPO=%s\n' "$(sed -n 's/^REPO=//p' "$d/meta.env")" >"$d/meta.env"
  run_complete done "$d"
  assert_eq 2 "$RC" "missing meta.env keys"
  printf 'REPO=%s\nRUN_BRANCH=nobranch\nBASE_SHA=deadbeef\n' "$(mktemp -d "$TMP_ROOT/r.XXXXXX")" >"$d/meta.env"
  run_complete done "$d"
  assert_eq 2 "$RC" "git failure"
}

run_tests
