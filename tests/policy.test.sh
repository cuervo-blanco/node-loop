#!/usr/bin/env bash
# Tests for scripts/policy: check, plan, review and council, every path and every exit code.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# new_run [policy-text]: print a run dir with an empty ledger; with an argument, also a policy snapshot named in meta.env.
new_run() {
  local d
  d=$(new_tmp)
  mkdir "$d/nodes"
  : >"$d/ledger.md"
  : >"$d/meta.env"
  if [ "$#" -gt 0 ]; then
    printf '%s' "$1" >"$d/policy.md"
    printf 'POLICY=%s\n' "$d/policy.md" >"$d/meta.env"
  fi
  printf '%s\n' "$d"
}

# add_node <run-dir> <id> [review-section-body]: write a plan node; the body, when given, becomes its ## Review section.
add_node() {
  local f="$1/nodes/$2.md"
  printf '# %s: x\n\n## Fence\n\n- a\n\n## Acceptance\n\n- [ ] x - `true`\n' "$2" >"$f"
  if [ "$#" -gt 2 ]; then
    printf '\n## Review\n\n%s\n' "$3" >>"$f"
  fi
  printf '\n## Depends on\n\nnone\n' >>"$f"
}

# escalate <run-dir> <id> <level> <focus>: append an escalate ledger line.
escalate() {
  printf '2026-11-04T00:00:00Z %s escalate round=1 level=%s -- %s\n' "$2" "$3" "$4" >>"$1/ledger.md"
}

# run_policy <args...>: run policy, set OUT (stdout) and RC; never fails the caller.
run_policy() {
  RC=0
  OUT=$("$SCRIPTS/policy" "$@" 2>"$ERR_FILE") || RC=$?
  ERR=$(cat "$ERR_FILE")
}
ERR_FILE=$(new_tmp)/err

test_check_valid_is_silent() {
  local f
  f=$(new_tmp)/policy.md
  printf 'Free text before.\n\n## Planning\n\ninvestigate\n\n## Review\n\n<!-- why -->\nspecialist\n' >"$f"
  run_policy check "$f"
  assert_eq 0 "$RC" "exit code"
  assert_eq "" "$OUT" "stdout"
  assert_eq "" "$ERR" "stderr"
}

test_check_bad_value_names_value() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Review\n\nthorough\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "exit code"
  assert_contains "$OUT" thorough
  assert_eq 1 "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "problem lines"
}

test_check_empty_and_multi_value_sections() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Planning\n\n## Review\n\nstandard\nspecialist\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "exit code"
  assert_contains "$OUT" '"## Planning" is empty'
  assert_contains "$OUT" '"## Review" has more than one value line'
}

test_check_unknown_repeated_and_spaced_headings() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Planning\n\nplan\n\n## Planning\n\nplan\n\n## Extra\n\nx\n\n##  Review\n\nstandard\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "exit code"
  assert_contains "$OUT" 'repeated heading "## Planning"'
  assert_contains "$OUT" 'unknown heading "## Extra"'
  assert_contains "$OUT" 'single space'
}

test_check_missing_file_is_usage_error() {
  run_policy check "$(new_tmp)/absent.md"
  assert_eq 2 "$RC" "exit code"
  assert_contains "$ERR" 'not found'
}

test_plan_without_policy_keeps_route() {
  local d
  d=$(new_run)
  run_policy plan "$d" direct
  assert_eq 0 "$RC" "exit code"
  assert_eq $'MODE=direct\nMIN=direct' "$OUT" "output"
}

test_plan_clamped_to_floor() {
  local d
  d=$(new_run $'## Planning\n\nplan\n')
  run_policy plan "$d" direct
  assert_eq $'MODE=plan\nMIN=plan' "$OUT" "raised to floor"
  run_policy plan "$d" plan
  assert_eq $'MODE=plan\nMIN=plan' "$OUT" "at floor"
  d=$(new_run $'## Planning\n\ninvestigate\n')
  run_policy plan "$d" plan
  assert_eq $'MODE=plan\nMIN=investigate' "$OUT" "above floor is kept"
}

test_plan_unknown_route_is_usage_error() {
  local d
  d=$(new_run)
  run_policy plan "$d" sprint
  assert_eq 2 "$RC" "exit code"
  assert_contains "$ERR" 'unknown route'
}

test_plan_invalid_snapshot_is_usage_error() {
  local d
  d=$(new_run $'## Planning\n\nsprint\n')
  run_policy plan "$d" direct
  assert_eq 2 "$RC" "exit code"
  assert_contains "$ERR" sprint
}

test_review_missing_section_is_standard() {
  local d
  d=$(new_run)
  add_node "$d" 01-a
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=standard\nMIN=standard\nREVIEWERS=1' "$OUT" "output"
}

test_review_floor_raises_declared_level() {
  local d
  d=$(new_run $'## Review\n\nspecialist\n')
  add_node "$d" 01-a $'standard\n\n- data loss on retry'
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=specialist\nMIN=specialist\nREVIEWERS=2\nFOCUS=data loss on retry' "$OUT" "output"
}

test_review_floor_without_focus_is_error() {
  local d
  d=$(new_run $'## Review\n\nspecialist\n')
  add_node "$d" 01-a
  run_policy review "$d" 01-a
  assert_eq 1 "$RC" "exit code"
  assert_contains "$ERR" 'no focus'
}

test_review_specialist_with_focus() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'specialist\n\n- security of the token path\n- public interface'
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=specialist\nMIN=standard\nREVIEWERS=3\nFOCUS=security of the token path\nFOCUS=public interface' "$OUT" "output"
}

test_review_specialist_without_focus_is_error() {
  local d
  d=$(new_run)
  add_node "$d" 01-a 'specialist'
  run_policy review "$d" 01-a
  assert_eq 1 "$RC" "exit code"
  assert_contains "$ERR" 'no focus'
}

test_review_focus_on_standard_is_error() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'standard\n\n- something'
  run_policy review "$d" 01-a
  assert_eq 1 "$RC" "exit code"
  assert_contains "$ERR" 'focus'
}

test_review_invalid_level_is_error() {
  local d
  d=$(new_run)
  add_node "$d" 01-a 'thorough'
  run_policy review "$d" 01-a
  assert_eq 1 "$RC" "exit code"
  assert_contains "$ERR" thorough
}

test_review_escalation_from_ledger() {
  local d
  d=$(new_run)
  add_node "$d" 01-a
  add_node "$d" 02-b
  escalate "$d" 01-a specialist "race in the queue"
  escalate "$d" 02-b council "irreversible migration"
  escalate "$d" 01-a council "ships to users"
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=council\nMIN=standard\nREVIEWERS=3\nFOCUS=race in the queue\nFOCUS=ships to users' "$OUT" "output"
}

test_review_escalation_keeps_declared_focuses_first() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'specialist\n\n- declared focus'
  escalate "$d" 01-a specialist "late focus"
  run_policy review "$d" 01-a
  assert_eq $'LEVEL=specialist\nMIN=standard\nREVIEWERS=3\nFOCUS=declared focus\nFOCUS=late focus' "$OUT" "output"
}

test_review_drops_repeated_focus() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'specialist\n\n- auth tokens'
  escalate "$d" 01-a specialist "auth tokens"
  escalate "$d" 01-a council "race in the queue"
  escalate "$d" 01-a council "race in the queue"
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=council\nMIN=standard\nREVIEWERS=3\nFOCUS=auth tokens\nFOCUS=race in the queue' "$OUT" "duplicate focus listed once"
}

test_review_html_comments_skipped() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'<!-- level: standard|specialist|council\n- example focus -->\nspecialist\n\n<!-- - hidden -->\n- real focus'
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=specialist\nMIN=standard\nREVIEWERS=2\nFOCUS=real focus' "$OUT" "output"
}

test_review_commented_headings_skipped() {
  local d
  d=$(new_run)
  add_node "$d" 01-a $'<!--\n## Review\ncouncil\n- hidden\n-->\nstandard'
  run_policy review "$d" 01-a
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=standard\nMIN=standard\nREVIEWERS=1' "$OUT" "output"
  add_node "$d" 02-b $'specialist\n<!--\n## Depends on\n-->\n- real focus'
  run_policy review "$d" 02-b
  assert_eq 0 "$RC" "exit code"
  assert_eq $'LEVEL=specialist\nMIN=standard\nREVIEWERS=2\nFOCUS=real focus' "$OUT" "output"
  run_policy council "$d"
  assert_eq skip "$OUT" "council"
}

test_check_commented_headings_skipped() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Planning\n\n<!--\n## Review\n## Review\n## Other\n-->\nplan\n' >"$f"
  run_policy check "$f"
  assert_eq 0 "$RC" "exit code"
  assert_eq "" "$OUT" "stdout"
}

test_review_bad_id_and_missing_node_are_usage_errors() {
  local d
  d=$(new_run)
  run_policy review "$d" Bad_Id
  assert_eq 2 "$RC" "bad id"
  run_policy review "$d" 09-absent
  assert_eq 2 "$RC" "missing node"
}

test_council_skip_when_no_node_is_council() {
  local d
  d=$(new_run)
  add_node "$d" 01-a
  add_node "$d" 02-b $'specialist\n\n- x'
  run_policy council "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq skip "$OUT" "output"
}

test_council_run_on_council_level() {
  local d
  d=$(new_run)
  add_node "$d" 01-a
  add_node "$d" 02-b $'council\n\n- cross-node failure'
  run_policy council "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq run "$OUT" "output"
}

test_council_run_on_floor() {
  local d
  d=$(new_run $'## Review\n\ncouncil\n')
  add_node "$d" 01-a $'standard\n\n- x'
  run_policy council "$d"
  assert_eq run "$OUT" "output"
}

test_council_run_after_escalation() {
  local d
  d=$(new_run)
  add_node "$d" 01-a
  escalate "$d" 01-a council "reviewer saw cross-node risk"
  run_policy council "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq run "$OUT" "output"
}

test_council_skip_with_no_plan_nodes() {
  local d
  d=$(new_run)
  run_policy council "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq skip "$OUT" "output"
}

test_council_fails_when_a_node_fails_review() {
  local d
  d=$(new_run)
  add_node "$d" 01-a 'specialist'
  run_policy council "$d"
  assert_eq 1 "$RC" "exit code"
  assert_eq "" "$OUT" "stdout"
  assert_contains "$ERR" '01-a'
}

test_limits_defaults_without_policy() {
  local d
  d=$(new_run)
  run_policy limits "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq "$(printf 'ROUNDS=4\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=2')" "$OUT" "stdout"
}

test_limits_defaults_without_meta_env() {
  local d
  d=$(new_tmp)
  run_policy limits "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq "$(printf 'ROUNDS=4\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=2')" "$OUT" "stdout"
}

test_limits_read_from_snapshot() {
  local d
  d=$(new_run $'## Rounds\n\n2\n\n## Concurrency\n\n1\n\n## Elapsed\n\n30\n')
  run_policy limits "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq "$(printf 'ROUNDS=2\nCONCURRENCY=1\nELAPSED=30\nCOUNCILS=2')" "$OUT" "stdout"
}

test_limits_partial_snapshot_keeps_defaults() {
  local d
  d=$(new_run $'## Elapsed\n\n<!-- minutes -->\n90\n')
  run_policy limits "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq "$(printf 'ROUNDS=4\nCONCURRENCY=4\nELAPSED=90\nCOUNCILS=2')" "$OUT" "stdout"
}

test_check_accepts_all_five_headings() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Planning\n\nplan\n\n## Review\n\nstandard\n\n## Rounds\n\n2\n\n## Concurrency\n\n1\n\n## Elapsed\n\n30\n' >"$f"
  run_policy check "$f"
  assert_eq 0 "$RC" "exit code"
  assert_eq "" "$OUT" "stdout"
}

test_check_bad_limit_values_name_value() {
  local f v
  f=$(new_tmp)/policy.md
  for v in 0 -1 2x 08; do
    printf '## Rounds\n\n%s\n' "$v" >"$f"
    run_policy check "$f"
    assert_eq 1 "$RC" "exit code for $v"
    assert_eq "\"## Rounds\" value \"$v\" is not a positive integer" "$OUT" "stdout for $v"
  done
}

test_check_empty_and_multi_limit_sections() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Elapsed\n\n## Concurrency\n\n1\n2\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "exit code"
  assert_contains "$OUT" '"## Elapsed" is empty'
  assert_contains "$OUT" '"## Concurrency" has more than one value line'
}

test_check_repeated_limit_heading() {
  local f
  f=$(new_tmp)/policy.md
  printf '## Rounds\n\n2\n\n## Rounds\n\n3\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "exit code"
  assert_contains "$OUT" 'repeated heading "## Rounds"'
}

test_limits_invalid_snapshot_is_usage_error() {
  local d
  d=$(new_run $'## Elapsed\n\n0\n')
  run_policy limits "$d"
  assert_eq 2 "$RC" "exit code"
  assert_eq "" "$OUT" "stdout"
  assert_contains "$ERR" 'invalid policy snapshot'
}

test_limits_missing_policy_file_and_run_dir_and_args() {
  local d
  d=$(new_run)
  printf 'POLICY=%s\n' "$d/absent.md" >"$d/meta.env"
  run_policy limits "$d"
  assert_eq 2 "$RC" "missing POLICY file"
  run_policy limits "$(new_tmp)/absent"
  assert_eq 2 "$RC" "missing run dir"
  run_policy limits
  assert_eq 2 "$RC" "no args"
}

test_limits_read_run_copy_without_policy_key() {
  local repo home d
  repo=$(make_repo)
  home=$(new_tmp)
  d=$(cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Run copy goal" | tail -n 1)
  assert_not_contains "$(cat "$d/meta.env")" 'POLICY='
  [ ! -f "$d/policy.md" ] || fail "run-init wrote policy.md without a repo policy"
  run_policy limits "$d"
  assert_eq "$(printf 'ROUNDS=4\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=2')" "$OUT" "defaults before the human writes the copy"
  printf '## Rounds\n\n6\n' >"$d/policy.md"
  run_policy limits "$d"
  assert_eq 0 "$RC" "exit code"
  assert_eq "$(printf 'ROUNDS=6\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=2')" "$OUT" "stdout"
  printf '## Rounds\n\n0\n' >"$d/policy.md"
  run_policy limits "$d"
  assert_eq 2 "$RC" "invalid run copy"
  assert_contains "$ERR" 'invalid policy snapshot'
}

test_councils_limit() {
  local f d
  f=$(new_tmp)/policy.md
  printf '## Councils\n\n3\n' >"$f"
  run_policy check "$f"
  assert_eq 0 "$RC" "3 is valid"
  assert_eq "" "$OUT" "stdout"
  printf '## Councils\n\n0\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "0 is rejected"
  assert_contains "$OUT" 'is not a positive integer'
  printf '## Councils\n\n2\n3\n' >"$f"
  run_policy check "$f"
  assert_eq 1 "$RC" "two value lines are rejected"
  assert_contains "$OUT" 'more than one value line'
  d=$(new_run $'## Councils\n\n3\n')
  run_policy limits "$d"
  assert_eq "$(printf 'ROUNDS=4\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=3')" "$OUT" "with the section"
  d=$(new_run $'## Rounds\n\n5\n')
  run_policy limits "$d"
  assert_eq "$(printf 'ROUNDS=5\nCONCURRENCY=4\nELAPSED=240\nCOUNCILS=2')" "$OUT" "without the section"
}

run_tests
