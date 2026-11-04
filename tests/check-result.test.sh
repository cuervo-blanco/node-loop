#!/usr/bin/env bash
# Regression tests for scripts/check-result with no project configuration.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# setup_case <changed-path>: sets $repo, $run_dir, $base, $head; the commit base..head changes only <changed-path>.
setup_case() {
  repo=$(make_repo)
  run_dir=$(new_tmp)/run
  mkdir -p "$run_dir/nodes"
  printf 'REPO=%q\n' "$repo" >"$run_dir/meta.env"
  printf '# 01-x: test\n\n## Fence\n\n- src/\n\n## Out of scope\n\n- other/\n' >"$run_dir/nodes/01-x.md"
  base=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/$(dirname "$1")"
  printf 'change\n' >"$repo/$1"
  git -C "$repo" add "$1"
  git -C "$repo" commit -q -m change
  head=$(git -C "$repo" rev-parse HEAD)
}

test_change_inside_fence_passes() {
  local rc=0 out
  setup_case src/a.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "" "$out" "output"
}

test_change_outside_fence_kicks_back() {
  local rc=0 out
  setup_case docs/b.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_eq "docs/b.txt" "$out" "printed paths"
  assert_contains "$(cat "$run_dir/ledger.md")" " 01-x fence round=1 paths=1 -- docs/b.txt"
  [ -f "$run_dir/reviews/01-x-r1.patch" ] || fail "patch not captured"
}

run_tests
