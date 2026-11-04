#!/usr/bin/env bash
# Tests for scripts/check-result: the no-specialist path unchanged, plus the specialist `## Owns` gate.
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

# The `## Specialist` block of skills/node-spec/template.md, kept verbatim, must not stop a run without specialists.
test_template_specialist_block_passes_without_config() {
  local rc=0 out tpl="$(dirname "${BASH_SOURCE[0]}")/../skills/node-spec/template.md"
  setup_case src/a.txt
  printf '\n' >>"$run_dir/nodes/01-x.md"
  awk '/^## Specialist/ { on = 1 } on' "$tpl" >>"$run_dir/nodes/01-x.md"
  grep -q '^<!--' "$run_dir/nodes/01-x.md" || fail "template block not copied"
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

# setup_specialist_case <specialist-name-in-node> <changed-path>...: like setup_case, but the run has a specialist
# `mod` owning own/ and src/ (written into meta.env directly), the plan node's fence is src/ and own/, and the
# node names the given specialist.
setup_specialist_case() {
  local named=$1 p
  shift
  repo=$(make_repo)
  run_dir=$(new_tmp)/run
  mkdir -p "$run_dir/nodes" "$run_dir/specialists"
  printf 'REPO=%q\nSPECIALISTS=%q\n' "$repo" "$run_dir/specialists" >"$run_dir/meta.env"
  printf '# mod: a module\n\n## Responsibilities\n\nDoes things.\n\n## Owns\n\n- own/\n- src/\n' >"$run_dir/specialists/mod.md"
  printf '# 01-x: test\n\n## Fence\n\n- src/\n- own/\n- docs/\n\n## Specialist\n\n%s\n' "$named" >"$run_dir/nodes/01-x.md"
  base=$(git -C "$repo" rev-parse HEAD)
  for p in "$@"; do
    mkdir -p "$repo/$(dirname "$p")"
    printf 'change\n' >"$repo/$p"
    git -C "$repo" add "$p"
  done
  git -C "$repo" commit -q -m change
  head=$(git -C "$repo" rev-parse HEAD)
}

test_owns_violation_inside_fence_kicks_back() {
  local rc=0 out
  setup_specialist_case mod src/a.txt docs/b.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_eq "docs/b.txt" "$out" "printed paths"
  assert_contains "$(cat "$run_dir/ledger.md")" " 01-x fence round=1 paths=1 -- docs/b.txt"
  [ -f "$run_dir/reviews/01-x-r1.patch" ] || fail "patch not captured"
}

test_fence_and_owns_violations_are_one_sorted_union() {
  local rc=0 out
  setup_specialist_case mod src/a.txt docs/b.txt zzz/c.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_eq "docs/b.txt
zzz/c.txt" "$out" "printed paths"
  assert_eq 1 "$(grep -c ' fence ' "$run_dir/ledger.md")" "fence ledger lines"
  assert_contains "$(cat "$run_dir/ledger.md")" " 01-x fence round=1 paths=2 -- docs/b.txt,zzz/c.txt"
}

test_change_inside_fence_and_owns_passes() {
  local rc=0 out
  setup_specialist_case mod src/a.txt own/b.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "" "$out" "output"
}

test_unknown_specialist_exits_2() {
  local rc=0 out
  setup_specialist_case ghost src/a.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 2 "$rc" "exit code"
  assert_contains "$out" "ghost"
}

test_specialist_none_ignores_owns() {
  local rc=0 out
  setup_specialist_case none docs/b.txt
  out=$("$SCRIPTS/check-result" "$run_dir" 01-x 1 "$base" "$head" 2>&1) || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "" "$out" "output"
}

run_tests
