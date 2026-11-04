#!/usr/bin/env bash
# Tests for scripts/fence-check: entry semantics, the optional heading argument and its usage errors.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# setup_case <path>...: sets $repo, $base, $head, $file; one commit changes exactly the given paths.
# $file holds a `## Fence` (exact, dir/ and pattern entries) and a separate `## Owns` section.
setup_case() {
  repo=$(make_repo)
  file=$(new_tmp)/node.md
  printf '# x\n\n## Fence\n\n- exact.txt\n- `src/` note\n- lib/*.sh\n\n## Owns\n\n- own/\n\n## Out of scope\n\n- other/\n' >"$file"
  base=$(git -C "$repo" rev-parse HEAD)
  local p
  for p in "$@"; do
    mkdir -p "$repo/$(dirname "$p")"
    printf 'change\n' >"$repo/$p"
    git -C "$repo" add "$p"
  done
  git -C "$repo" commit -q -m change
  head=$(git -C "$repo" rev-parse HEAD)
}

test_three_args_exact_dir_and_pattern_pass() {
  local rc=0 out
  setup_case exact.txt src/deep/a.txt lib/x/y.sh
  out=$(cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" "$head") || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "" "$out" "output"
}

test_three_args_report_paths_outside_fence() {
  local rc=0 out
  setup_case exact.txt exact.txt.bak srcx/a.txt lib/a.txt own/a.txt
  out=$(cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" "$head") || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_eq "exact.txt.bak
lib/a.txt
own/a.txt
srcx/a.txt" "$out" "printed paths"
}

test_owns_heading_reports_only_paths_outside_owns() {
  local rc=0 out
  setup_case own/a.txt own/deep/b.txt src/a.txt
  out=$(cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" "$head" Owns) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_eq "src/a.txt" "$out" "printed paths"
}

test_owns_heading_clean_exits_zero() {
  local rc=0 out
  setup_case own/a.txt
  out=$(cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" "$head" Owns) || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "" "$out" "output"
}

test_missing_named_section_is_usage_error() {
  local rc=0 err
  setup_case own/a.txt
  err=$(cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" "$head" Docs 2>&1) || rc=$?
  assert_eq 2 "$rc" "exit code"
  assert_contains "$err" "no '## Docs' section"
}

test_wrong_argument_count_is_usage_error() {
  local rc=0
  setup_case own/a.txt
  (cd "$repo" && "$SCRIPTS/fence-check" "$file" "$base" 2>/dev/null) || rc=$?
  assert_eq 2 "$rc" "exit code"
}

run_tests
