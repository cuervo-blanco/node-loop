#!/usr/bin/env bash
# Tests for scripts/specialists: check, models and route, every rule and every exit code.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

FULL='# full: the full module

## Responsibilities

Does everything.

## Owns

- src/full/
- `lib/*.sh` note

## Docs

- README.md

## Verify

- `bash tests/run`

## Model

anthropic/claude-sonnet-4:high
'

MINIMAL='# minimal: the small module

## Responsibilities

Does little.

## Owns

- src/minimal.ts
'

# setup_dir: sets $repo and $dir (an empty specialists dir inside the repo).
setup_dir() {
  repo=$(make_repo)
  dir="$repo/.node-loop/specialists"
  mkdir -p "$dir"
}

# check_rc <expected-rc>: run check on $dir/$repo, set $out, assert the exit code.
check_rc() {
  local rc=0
  out=$("$SCRIPTS/specialists" check "$dir" "$repo" 2>&1) || rc=$?
  assert_eq "$1" "$rc" "check exit code"
}

# bad_file <stem> <content>: write one specialist file and expect exit 1.
bad_file() {
  setup_dir
  printf '%s' "$2" >"$dir/$1.md"
  check_rc 1
}

test_usage_without_arguments() {
  local rc=0
  "$SCRIPTS/specialists" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "no arguments"
  rc=0
  "$SCRIPTS/specialists" bogus >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "unknown subcommand"
}

test_check_valid_directory_is_silent() {
  setup_dir
  printf '%s' "$FULL" >"$dir/full.md"
  printf '%s' "$MINIMAL" >"$dir/minimal.md"
  check_rc 0
  assert_eq "" "$out" "output"
}

test_check_usage_errors() {
  local rc=0
  setup_dir
  "$SCRIPTS/specialists" check "$dir" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "missing repo root argument"
  rc=0
  "$SCRIPTS/specialists" check "$repo/nope" "$repo" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "missing directory"
}

test_check_bad_stem() {
  bad_file Bad_Name '# Bad_Name: x

## Responsibilities

r

## Owns

- a
'
  assert_contains "$out" "Bad_Name.md: "
  assert_contains "$out" "does not match"
}

test_check_reserved_name_none() {
  bad_file none '# none: x

## Responsibilities

r

## Owns

- src/
'
  assert_contains "$out" "none.md: "
  assert_contains "$out" "reserved"
}

test_check_heading_extra_space() {
  bad_file api '# api: x

## Responsibilities

r

##  Owns

- src/
'
  assert_contains "$out" "api.md: "
  assert_contains "$out" "exactly"
}

test_check_heading_trailing_space_is_valid() {
  setup_dir
  printf '# api: x\n## Responsibilities  \nr\n## Owns \n- src/\n' >"$dir/api.md"
  check_rc 0
  assert_eq "" "$out" "silent"
}

test_check_name_differs_from_stem() {
  bad_file alpha '# beta: x

## Responsibilities

r

## Owns

- a
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'name "beta" differs'
}

test_check_missing_responsibilities() {
  bad_file alpha '# alpha: x

## Owns

- a
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'missing "## Responsibilities"'
}

test_check_blank_responsibilities() {
  bad_file alpha '# alpha: x

## Responsibilities

   

## Owns

- a
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Responsibilities" is blank'
}

test_check_owns_without_items() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

just prose
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'no "- " items'
}

test_check_missing_owns() {
  bad_file alpha '# alpha: x

## Responsibilities

r
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'missing "## Owns"'
}

test_check_unknown_heading() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Notes

hi
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'unknown heading "## Notes"'
}

test_check_repeated_heading() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Owns

- b
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" 'repeated heading "## Owns"'
}

test_check_docs_path_missing() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Docs

- README.md
- docs/missing.md
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "docs/missing.md"
  assert_not_contains "$out" "found under repo root: README.md"
}

test_check_verify_without_backticks() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Verify

- bash tests/run
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "backticked command"
}

test_check_model_without_slash() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Model

sonnet
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "## Model must be provider/model-id"
}

test_check_first_line_without_summary() {
  bad_file alpha '# alpha:

## Responsibilities

r

## Owns

- a
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "first line must be"
}

test_check_first_line_malformed() {
  bad_file alpha 'alpha: x

## Responsibilities

r

## Owns

- a
'
  assert_contains "$out" "alpha.md: first line must be"
}

test_check_owns_empty_item() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- 
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Owns" has no "- " items'
}

test_check_owns_prose_line() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a
src/b
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Owns" line is not a "- " item: src/b'
}

test_check_docs_empty_item() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Docs

- 
- README.md
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Docs" has an empty item'
}

test_check_docs_path_outside_repo() {
  setup_dir
  : >"$repo/../outside-$$.md"
  printf '%s' '# alpha: x

## Responsibilities

r

## Owns

- a

## Docs

- ../outside-'"$$"'.md
- /etc/hosts
' >"$dir/alpha.md"
  check_rc 1
  rm -f "$repo/../outside-$$.md"
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "not repo-relative: ../outside-$$.md"
  assert_contains "$out" "not repo-relative: /etc/hosts"
}

test_check_verify_prose_line() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Verify

bash tests/run
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Verify" line is not a "- " item: bash tests/run'
}

test_check_verify_two_commands() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Verify

- `bash tests/run` and `bash -n x`
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "exactly one backticked command"
}

test_check_verify_absolute_command() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Verify

- `/bin/echo verified`
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "repo-relative"
}

test_check_verify_cd_command() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Verify

- `cd /tmp && bash tests/run`
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "repo-relative"
}

test_check_model_blank() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Model

'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" '"## Model" is blank'
}

test_check_model_multiple_lines() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Model

a/b
c/d
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "## Model must be one line"
}

test_check_model_whitespace() {
  bad_file alpha '# alpha: x

## Responsibilities

r

## Owns

- a

## Model

anthropic/claude sonnet
'
  assert_contains "$out" "alpha.md: "
  assert_contains "$out" "without whitespace"
}

test_check_reports_each_file() {
  setup_dir
  printf '%s' "$MINIMAL" >"$dir/minimal.md"
  printf '# one: x\n' >"$dir/one.md"
  printf '# two: x\n' >"$dir/two.md"
  check_rc 1
  assert_contains "$out" "one.md: "
  assert_contains "$out" "two.md: "
  assert_not_contains "$out" "minimal.md: "
}

test_models_sorted_and_omits_unset() {
  local rc=0 out
  setup_dir
  printf '%s' "$FULL" >"$dir/full.md"
  printf '%s' "$MINIMAL" >"$dir/minimal.md"
  sed 's/full/aaa/; s/anthropic\/claude-sonnet-4:high/openai\/gpt-5/' <<<"$FULL" >"$dir/aaa.md"
  out=$("$SCRIPTS/specialists" models "$dir") || rc=$?
  assert_eq 0 "$rc" "exit code"
  assert_eq "aaa openai/gpt-5
full anthropic/claude-sonnet-4:high" "$out" "models output"
}

test_models_usage_errors() {
  local rc=0
  "$SCRIPTS/specialists" models >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "no arguments"
  rc=0
  "$SCRIPTS/specialists" models "$(new_tmp)/nope" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "missing directory"
}

# setup_run <meta-env-content> <specialist-section-or-empty>: sets $run_dir with snapshot dir $snap and plan node 01-x.
setup_run() {
  run_dir=$(new_tmp)/run
  snap="$run_dir/specialists"
  mkdir -p "$run_dir/nodes" "$snap"
  printf '%s' "$FULL" >"$snap/full.md"
  printf '%s' "$MINIMAL" >"$snap/minimal.md"
  printf '%s' "$1" >"$run_dir/meta.env"
  printf '# 01-x: test\n\n## Fence\n\n- src/\n%s' "$2" >"$run_dir/nodes/01-x.md"
}

# route_rc <expected-rc> [node-id]: run route, set $out (stdout only) and assert the exit code.
route_rc() {
  local rc=0
  out=$("$SCRIPTS/specialists" route "$run_dir" "${2:-01-x}" 2>/dev/null) || rc=$?
  assert_eq "$1" "$rc" "route exit code"
}

test_route_without_section_prints_nothing() {
  setup_run "$(printf 'SPECIALISTS=%q\n' "$(new_tmp)/run/specialists")" ""
  route_rc 0
  assert_eq "" "$out" "output"
}

test_route_none_prints_nothing() {
  setup_run "" "$(printf '\n## Specialist\n\nnone\n')"
  route_rc 0
  assert_eq "" "$out" "output"
}

test_route_skips_one_line_comment() {
  setup_run "" "$(printf '\n## Specialist\n\n<!-- note -->\nnone\n')"
  route_rc 0
  assert_eq "" "$out" "output"
}

test_route_skips_multi_line_comment() {
  setup_run "" "$(printf '\n## Specialist\n\n<!--\nmulti\n-->\nfull\n')"
  printf 'SPECIALISTS=%q\n' "$snap" >"$run_dir/meta.env"
  route_rc 0
  assert_contains "$out" "SPECIALIST=$snap/full.md"
}

test_route_named_with_model() {
  setup_run "" "$(printf '\n## Specialist\n\n`full`\n')"
  printf 'SPECIALISTS=%q\n' "$snap" >"$run_dir/meta.env"
  route_rc 0
  assert_eq "SPECIALIST=$snap/full.md
MODEL=anthropic/claude-sonnet-4:high" "$out" "output"
}

test_route_named_without_model() {
  setup_run "" "$(printf '\n## Specialist\n\nminimal\n')"
  printf 'SPECIALISTS=%q\n' "$snap" >"$run_dir/meta.env"
  route_rc 0
  assert_eq "SPECIALIST=$snap/minimal.md" "$out" "output"
}

test_route_unknown_name_exits_1() {
  setup_run "" "$(printf '\n## Specialist\n\nghost\n')"
  printf 'SPECIALISTS=%q\n' "$snap" >"$run_dir/meta.env"
  route_rc 1
  assert_eq "" "$out" "stdout"
}

test_route_without_specialists_in_meta_exits_1() {
  setup_run 'REPO=/tmp/x
' "$(printf '\n## Specialist\n\nfull\n')"
  route_rc 1
  assert_eq "" "$out" "stdout"
}

test_route_invalid_id_exits_2() {
  setup_run "" ""
  route_rc 2 "bad_id"
}

test_route_missing_node_file_exits_2() {
  setup_run "" ""
  route_rc 2 "02-missing"
}

test_route_usage_exits_2() {
  local rc=0
  "$SCRIPTS/specialists" route "$(new_tmp)" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc" "missing node id"
}

run_tests
