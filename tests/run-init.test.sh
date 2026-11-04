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
  [ ! -e "$run_dir/policy.md" ] || fail "policy.md must not exist without project config"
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

# commit_specialists <repo> <file>...: write and commit files under .node-loop/specialists/.
commit_specialists() {
  local repo=$1 f
  shift
  mkdir -p "$repo/.node-loop/specialists"
  for f in "$@"; do
    printf '# %s: summary\n\n## Responsibilities\n\nDoes things.\n' "${f%.*}" >"$repo/.node-loop/specialists/$f"
  done
  git -C "$repo" add .node-loop
  git -C "$repo" commit -q -m "add specialists"
}

test_specialists_are_snapshotted() {
  local repo home run_dir SPECIALISTS=""
  repo=$(make_repo)
  home=$(new_tmp)
  commit_specialists "$repo" alpha.md beta.md
  run_dir=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" | tail -n 1)
  cmp "$repo/.node-loop/specialists/alpha.md" "$run_dir/specialists/alpha.md" || fail "alpha.md differs"
  cmp "$repo/.node-loop/specialists/beta.md" "$run_dir/specialists/beta.md" || fail "beta.md differs"
  assert_eq "alpha.md
beta.md" "$(ls "$run_dir/specialists")" "snapshot contents"
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  assert_eq "$run_dir/specialists" "$SPECIALISTS" "SPECIALISTS"
}

test_dir_without_markdown_is_absent_config() {
  local repo home run_dir
  repo=$(make_repo)
  home=$(new_tmp)
  commit_specialists "$repo" notes.txt
  run_dir=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" | tail -n 1)
  [ ! -e "$run_dir/specialists" ] || fail "specialists/ must not exist without *.md"
  assert_not_contains "$(cat "$run_dir/meta.env")" "SPECIALISTS"
}

# commit_policy <repo>: write and commit .node-loop/policy.md.
commit_policy() {
  local repo=$1
  mkdir -p "$repo/.node-loop"
  printf 'Free text.\n\n## Planning\n\ninvestigate\n\n## Review\n\nspecialist\n' >"$repo/.node-loop/policy.md"
  git -C "$repo" add .node-loop
  git -C "$repo" commit -q -m "add policy"
}

test_policy_is_snapshotted() {
  local repo home run_dir POLICY=""
  repo=$(make_repo)
  home=$(new_tmp)
  commit_policy "$repo"
  run_dir=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" | tail -n 1)
  cmp "$repo/.node-loop/policy.md" "$run_dir/policy.md" || fail "policy.md differs"
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  assert_eq "$run_dir/policy.md" "$POLICY" "POLICY"
}

test_policy_after_specialists() {
  local repo home run_dir
  repo=$(make_repo)
  home=$(new_tmp)
  commit_specialists "$repo" alpha.md
  commit_policy "$repo"
  run_dir=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Add a thing" | tail -n 1)
  assert_eq "REPO
BASE_BRANCH
RUN_BRANCH
BASE_SHA
SPECIALISTS
POLICY" "$(cut -d= -f1 "$run_dir/meta.env")" "meta.env keys"
}

run_tests
