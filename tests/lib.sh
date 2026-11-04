#!/usr/bin/env bash
# Shared helpers for tests/*.test.sh; sourced, never executed.
# Hermetic by construction: everything lives under one temp root removed on exit, HOME points into it,
# git ignores the user's and the system's config, and `omp` is a stub (stub_omp), never the real CLI.
# Test files start with `set -euo pipefail`, source this file, define test_* functions and end with run_tests.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPTS="$ROOT/skills/node-loop/scripts"

# One root created here, in the main shell: a trap set from inside $(new_tmp) would die with that subshell.
TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir "$TMP_ROOT/home"
export HOME="$TMP_ROOT/home"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

# new_tmp: print a fresh empty directory under the temp root.
new_tmp() {
  mktemp -d "$TMP_ROOT/t.XXXXXX"
}

# make_repo: print a new git repo on branch main with a local identity and one commit.
make_repo() {
  local d
  d=$(new_tmp)/repo
  mkdir "$d"
  git -C "$d" init -q
  git -C "$d" symbolic-ref HEAD refs/heads/main
  git -C "$d" config user.name "Test User"
  git -C "$d" config user.email "test@example.com"
  git -C "$d" config commit.gpgsign false
  printf 'seed\n' >"$d/README.md"
  git -C "$d" add README.md
  git -C "$d" commit -q -m "seed"
  printf '%s\n' "$d"
}

# stub_omp <state-dir>: write <state-dir>/bin/omp and default settings; callers prepend <state-dir>/bin to PATH.
# The stub serves `omp config get <key>` from <state-dir>/config/<key> (exit 1 when absent)
# and `omp models --json` from <state-dir>/models.json.
stub_omp() {
  local s=$1
  mkdir -p "$s/bin" "$s/config"
  cat >"$s/bin/omp" <<STUB
#!/usr/bin/env bash
state='$s'
if [ "\${1:-}" = config ] && [ "\${2:-}" = get ] && [ "\$#" -eq 3 ]; then
  [ -f "\$state/config/\$3" ] || exit 1
  cat "\$state/config/\$3"
elif [ "\${1:-}" = models ] && [ "\${2:-}" = --json ]; then
  cat "\$state/models.json"
else
  echo "omp stub: unsupported: \$*" >&2
  exit 2
fi
STUB
  chmod +x "$s/bin/omp"
  printf '%s\n' '{"node-plan":"anthropic/claude-opus-4:high","node-implement":"anthropic/claude-sonnet-4","node-review":"openai/gpt-5:high","node-chair":"anthropic/claude-opus-4","council-seat-1":"anthropic/claude-opus-4","council-seat-2":"openai/gpt-5","council-seat-3":"anthropic/claude-sonnet-4"}' >"$s/config/modelRoles"
  printf '%s\n' true >"$s/config/task.isolation.enabled"
  printf '%s\n' branch >"$s/config/task.isolation.merge"
  printf '%s\n' false >"$s/config/task.isolation.apply"
  printf '%s\n' off >"$s/config/task.perCallModel"
  printf '%s\n' '{}' >"$s/config/task.agentModelOverrides"
  printf '%s\n' '[]' >"$s/config/task.perCallModelAllow"
  printf '%s\n' '[{"selector":"anthropic/claude-opus-4"},{"selector":"anthropic/claude-sonnet-4"},{"selector":"openai/gpt-5"}]' >"$s/models.json"
}

# fail <msg>: report on stderr and end the current test (or the file's top level) with status 1.
fail() {
  printf 'assertion failed: %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "${3:-values differ}: expected [$1], got [$2]"
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) fail "${3:-missing text}: [$2] not in [$1]" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) fail "${3:-unexpected text}: [$2] found in [$1]" ;;
  esac
}

# run_tests: run every test_* function in its own subshell, print ok/FAIL per function, exit 1 on any failure.
run_tests() {
  local fn log rc failed=0
  log=$(new_tmp)/out
  for fn in $(compgen -A function | grep '^test_' | sort); do
    # Background + wait: a subshell inside `||` or `if` would silently disable errexit for the test body.
    ( "$fn" ) >"$log" 2>&1 &
    rc=0
    wait $! || rc=$?
    if [ "$rc" -eq 0 ]; then
      printf 'ok %s\n' "$fn"
    else
      printf 'FAIL %s\n' "$fn"
      sed 's/^/    /' "$log"
      failed=1
    fi
  done
  exit "$failed"
}
