#!/usr/bin/env bash
# Regression tests for scripts/preflight with no project configuration.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Runs preflight in a fresh repo with the stub omp; sets $out and $rc, leaves $state for tweaks.
run_preflight() {
  local repo
  repo=$(make_repo)
  rc=0
  out=$(cd "$repo" && PATH="$state/bin:$PATH" "$SCRIPTS/preflight" 2>&1) || rc=$?
}

test_default_stub_is_ok() {
  state=$(new_tmp)
  stub_omp "$state"
  run_preflight
  assert_eq 0 "$rc" "exit code"
  assert_eq ok "$out" "output"
}

test_missing_role_is_reported() {
  state=$(new_tmp)
  stub_omp "$state"
  sed 's/"node-review":"[^"]*",//' "$state/config/modelRoles" >"$state/config/modelRoles.new"
  mv "$state/config/modelRoles.new" "$state/config/modelRoles"
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "model role missing: node-review"
  assert_contains "$out" "Run: exitnode setup"
}

run_tests
