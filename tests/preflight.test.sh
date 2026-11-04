#!/usr/bin/env bash
# Regression tests for scripts/preflight, without and with project configuration (.node-loop/specialists/).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Runs preflight in $repo (a fresh repo unless the test made one) with the stub omp; sets $out and $rc.
run_preflight() {
  repo=${repo:-$(make_repo)}
  rc=0
  out=$(cd "$repo" && PATH="$state/bin:$PATH" "$SCRIPTS/preflight" 2>&1) || rc=$?
}

# add_specialist <name> [model]: commit-free specialist file in $repo, with a ## Model when given.
add_specialist() {
  mkdir -p "$repo/.node-loop/specialists"
  {
    printf '# %s: a module\n\n## Responsibilities\n\nDoes things.\n\n## Owns\n\n- src/%s/\n' "$1" "$1"
    if [ -n "${2:-}" ]; then
      printf '\n## Model\n\n%s\n' "$2"
    fi
  } >"$repo/.node-loop/specialists/$1.md"
}

# model_setup <state> <repo> : fresh state and repo for a model case.
model_setup() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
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

test_no_model() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  add_specialist api
  run_preflight
  assert_eq 0 "$rc" "exit code"
  assert_eq ok "$out" "output with valid specialists and no model, perCallModel off"
}

test_invalid_specialist() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop/specialists"
  printf '# api: broken\n' >"$repo/.node-loop/specialists/api.md"
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist config invalid: api.md: "
  assert_contains "$out" "Fix: edit .node-loop/specialists/"
  assert_not_contains "$out" "Run: exitnode setup"
}

test_symlinked_invalid_specialist() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop/specialists"
  printf '# api: broken\n' >"$repo/real-api.txt"
  ln -s ../../real-api.txt "$repo/.node-loop/specialists/api.md"
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist config invalid: api.md: "
}

test_valid_policy_is_ok() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop"
  printf 'Free text.\n\n## Planning\n\ninvestigate\n\n## Review\n\nspecialist\n' >"$repo/.node-loop/policy.md"
  run_preflight
  assert_eq 0 "$rc" "exit code"
  assert_eq ok "$out" "output with a valid policy file"
}

test_invalid_policy_is_reported() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop"
  printf '## Planning\n\nsometimes\n' >"$repo/.node-loop/policy.md"
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "policy config invalid: "
  assert_contains "$out" "sometimes"
  assert_contains "$out" 'Fix: edit .node-loop/policy.md (README "Project configuration")'
}

test_policy_problem_skips_setup_hint() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop"
  printf '## Bogus\n\nx\n' >"$repo/.node-loop/policy.md"
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "policy config invalid: "
  assert_not_contains "$out" "Run: exitnode setup"
}

test_policy_check_usage_error_is_reported() {
  state=$(new_tmp)
  stub_omp "$state"
  repo=$(make_repo)
  mkdir -p "$repo/.node-loop"
  printf '## Planning\n\ninvestigate\n' >"$repo/.node-loop/policy.md"
  local scripts_copy
  scripts_copy=$(new_tmp)/scripts
  cp -R "$SCRIPTS" "$scripts_copy"
  printf '#!/usr/bin/env bash\necho "policy: stub usage error" >&2\nexit 2\n' >"$scripts_copy/policy"
  chmod +x "$scripts_copy/policy"
  rc=0
  out=$(cd "$repo" && PATH="$state/bin:$PATH" "$scripts_copy/preflight" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "policy config invalid: policy check failed: policy: stub usage error"
  assert_contains "$out" 'Fix: edit .node-loop/policy.md (README "Project configuration")'
  assert_not_contains "$out" "Run: exitnode setup"
}

test_suffixed_allow_entry_does_not_grant() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  printf '%s\n' '["anthropic/claude-opus-4:high"]' >"$state/config/task.perCallModelAllow"
  add_specialist api anthropic/claude-opus-4:high
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist model not allowed: api = anthropic/claude-opus-4:high"
}

test_model_needs_per_call_model_on() {
  model_setup
  add_specialist api anthropic/claude-sonnet-4
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "task.perCallModel is 'off', expected 'on'"
  assert_contains "$out" "Fix: edit .node-loop/specialists/"
  assert_not_contains "$out" "Run: exitnode setup"
}

test_model_unresolved() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  add_specialist api acme/ghost-1
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist model unresolved: api = acme/ghost-1"
}

test_model_not_granted() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  printf '%s\n' '[{"selector":"anthropic/claude-opus-4"},{"selector":"anthropic/claude-sonnet-4"},{"selector":"openai/gpt-5"},{"selector":"acme/extra-1"}]' >"$state/models.json"
  add_specialist api acme/extra-1
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist model not granted: api = acme/extra-1"
  assert_not_contains "$out" "specialist model unresolved"
}

test_model_not_allowed() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  printf '%s\n' '["openai/gpt-5"]' >"$state/config/task.perCallModelAllow"
  add_specialist api anthropic/claude-sonnet-4
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "specialist model not allowed: api = anthropic/claude-sonnet-4"
}

test_agent_override_for_implementer() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  printf '%s\n' '{"node-implementer":"openai/gpt-5"}' >"$state/config/task.agentModelOverrides"
  add_specialist api anthropic/claude-sonnet-4
  run_preflight
  assert_eq 1 "$rc" "exit code"
  assert_contains "$out" "task.agentModelOverrides sets node-implementer"
}

test_granted_model_with_suffix_is_ok() {
  model_setup
  printf '%s\n' on >"$state/config/task.perCallModel"
  printf '%s\n' '["anthropic/claude-opus-4"]' >"$state/config/task.perCallModelAllow"
  add_specialist api anthropic/claude-opus-4:high
  run_preflight
  assert_eq 0 "$rc" "exit code"
  assert_eq ok "$out" "output"
}

run_tests
