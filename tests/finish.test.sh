#!/usr/bin/env bash
# Tests for scripts/finish: required checks run at the final RUN_BRANCH revision in a throwaway worktree.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# new_run <run-branch> <checks-body>: print a run dir for a fresh repo (meta.env, brief.md, empty ledger).
# REPO is left on `main`; RUN_BRANCH is created from it when it is not `main`.
new_run() {
  local repo d base
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  [ "$1" = main ] || git -C "$repo" branch "$1"
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=%s\nBASE_SHA=%s\n' "$repo" "$1" "$base" >"$d/meta.env"
  printf '# Brief\n\n## Checks\n\n%s\n' "$2" >"$d/brief.md"
  : >"$d/ledger.md"
  printf '%s\n' "$d"
}

# repo_of <run-dir>: print REPO from meta.env.
repo_of() {
  sed -n 's/^REPO=//p' "$1/meta.env"
}

# plan_done <run-dir>: log the decisions a finished plan phase leaves.
plan_done() {
  "$SCRIPTS/ledger" "$1" plan approved
  "$SCRIPTS/ledger" "$1" council skipped -- no code
}

# run_finish <run-dir>: set OUT (stdout), ERR and RC; never fails the caller.
run_finish() {
  RC=0
  OUT=$("$SCRIPTS/finish" "$1" 2>"$ERR_FILE") || RC=$?
  ERR=$(cat "$ERR_FILE")
}
ERR_FILE=$(new_tmp)/err

# assert_repo_untouched <run-dir>: one worktree entry and a clean status in the target repo.
assert_repo_untouched() {
  local repo
  repo=$(repo_of "$1")
  assert_eq 1 "$(git -C "$repo" worktree list | wc -l | tr -d '[:space:]')" "worktree entries"
  assert_eq "" "$(git -C "$repo" status --porcelain)" "repo status"
}

# last_lines <run-dir> <n>: the last n ledger lines without their timestamps.
last_lines() {
  tail -n "$2" "$1/ledger.md" | cut -d' ' -f2-
}

test_zero_plan_nodes_ends_done() {
  local d sha
  d=$(new_run main '- `true`')
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$OUT" "stdout"
  assert_eq "run checks sha=$sha failed=0
run done" "$(last_lines "$d" 2)" "ledger tail"
  assert_eq "done
Checks log: checks/$sha.md" "$(cat "$d/outcome.md")" "outcome.md"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ true' "checks log"
  assert_repo_untouched "$d"
}

test_locked_worktree_is_still_removed() {
  local d
  d=$(new_run main '- `git worktree lock .`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_repo_untouched "$d"
}

test_failing_check_ends_incomplete() {
  local d sha
  d=$(new_run main '- `echo boom-output; false`')
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check failed: echo boom-output; false (brief)" "reason"
  assert_contains "$OUT" "unmet: required checks have not passed at ${sha:0:7}" "gate reason"
  assert_eq "OUTCOME=incomplete" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
  assert_contains "$(last_lines "$d" 2)" "run checks sha=$sha failed=1" "checks line"
  assert_contains "$(last_lines "$d" 1)" "run incomplete reason=requirements -- unmet: check failed: echo boom-output; false (brief)" "incomplete line"
  assert_eq "incomplete" "$(sed -n '1p' "$d/outcome.md")" "outcome.md line 1"
  assert_contains "$(cat "$d/outcome.md")" "- unmet: check failed: echo boom-output; false (brief)" "outcome reason"
  assert_contains "$(cat "$d/checks/$sha.md")" "boom-output" "log keeps the output"
  assert_contains "$(cat "$d/checks/$sha.md")" "exit 1" "log keeps the exit code"
  assert_repo_untouched "$d"
}

test_brief_without_check_command_exits_2() {
  local d before
  d=$(new_run main 'run the suite somehow')
  plan_done "$d"
  before=$(cat "$d/ledger.md")
  run_finish "$d"
  assert_eq 2 "$RC" "exit"
  assert_eq "finish: brief.md has no command under ## Checks" "$ERR" "stderr"
  assert_eq "$before" "$(cat "$d/ledger.md")" "ledger unchanged"
  [ ! -e "$d/outcome.md" ] || fail "outcome.md written"
  assert_repo_untouched "$d"
}

test_acceptance_runs_in_a_worktree_at_run_branch_head() {
  local d repo sha
  d=$(new_run run '- `true`')
  repo=$(repo_of "$d")
  git -C "$repo" checkout -q run
  printf 'x\n' >"$repo/only-on-run.txt"
  git -C "$repo" add only-on-run.txt
  git -C "$repo" commit -q -m "01-a: goal"
  git -C "$repo" checkout -q main
  sha=$(git -C "$repo" rev-parse run)
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] runs in a worktree - `test -f .git && test -f only-on-run.txt && touch leaked.flag`\n- [ ] no command here\n- [ ] dup - `true`\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit (plan node not merged)"
  assert_contains "$OUT" "unmet: 01-a not integrated (last event: none)" "gate reason"
  assert_not_contains "$OUT" "check failed" "no command failed"
  assert_contains "$(last_lines "$d" 3)" "run checks sha=$sha failed=0" "checks line"
  assert_contains "$(cat "$d/checks/$sha.md")" '## 01-a acceptance' "source"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ test -f .git && test -f only-on-run.txt && touch leaked.flag' "command"
  assert_eq 1 "$(grep -c '^\$ true$' "$d/checks/$sha.md")" "duplicate ran once"
  [ ! -e "$repo/leaked.flag" ] || fail "command ran in REPO"
  assert_repo_untouched "$d"
}

test_routed_specialist_verify_command_is_run() {
  local d sha
  d=$(new_run main '- `true`')
  mkdir "$d/specialists"
  printf '# spec: s\n\n## Responsibilities\n\nx\n\n## Owns\n\n- a\n\n## Verify\n\n- `echo verify-ran`\n' >"$d/specialists/spec.md"
  printf 'SPECIALISTS=%s\n' "$d/specialists" >>"$d/meta.env"
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `true`\n\n## Specialist\n\nspec\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_contains "$(cat "$d/checks/$sha.md")" '## 01-a verify' "source"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ echo verify-ran' "verify command"
  assert_contains "$(cat "$d/checks/$sha.md")" 'verify-ran' "verify output"
  assert_repo_untouched "$d"
}

test_unroutable_specialist_exits_2() {
  local d before
  d=$(new_run main '- `true`')
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `true`\n\n## Specialist\n\nspec\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  before=$(cat "$d/ledger.md")
  run_finish "$d"
  assert_eq 2 "$RC" "exit"
  assert_eq "$before" "$(cat "$d/ledger.md")" "ledger unchanged"
  assert_repo_untouched "$d"
}

test_missing_run_dir_is_usage_error() {
  run_finish "$TMP_ROOT/nope"
  assert_eq 2 "$RC" "exit"
  assert_contains "$ERR" "finish: run dir not found" "stderr"
}

run_tests
