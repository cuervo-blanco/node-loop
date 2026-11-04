#!/usr/bin/env bash
# Regression tests for scripts/run-init with no project configuration.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

test_clean_repo_creates_run() {
  local repo home run_dir
  repo=$(make_repo)
  home=$(new_tmp)
  run_dir=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" | tail -n 1)
  [ -d "$run_dir" ] || fail "run dir not created: $run_dir"
  assert_eq "REPO
BASE_BRANCH
RUN_BRANCH
BASE_SHA" "$(cut -d= -f1 "$run_dir/meta.env")" "meta.env keys"
  [ ! -e "$run_dir/specialists" ] || fail "specialists/ must not exist without project config"
  assert_eq "Add a thing" "$(cat "$run_dir/goal.md")" "goal.md"
  assert_contains "$(cat "$run_dir/ledger.md")" " run start "
  assert_contains "$(git -C "$repo" symbolic-ref --short HEAD)" "node-loop/"
}

test_untracked_file_is_dirty() {
  local repo home rc=0 out
  repo=$(make_repo)
  home=$(new_tmp)
  printf 'x\n' >"$repo/untracked.txt"
  out=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "dirty"
}

run_tests
