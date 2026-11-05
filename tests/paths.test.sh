#!/usr/bin/env bash
# Execution-path tests: drive the real scripts (run-init, policy, ledger) the way the orchestrator chains them
# on each planning route and review-level path, and check the decisions each step prints and records.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TEMPLATE="$ROOT/skills/node-spec/template.md"

# start_run [policy-text]: print a run dir made by run-init in a fresh repo; with an argument, the repo
# commits .node-loop/policy.md with that text first, so the run snapshots it.
start_run() {
  local repo home
  repo=$(make_repo)
  home=$(new_tmp)
  if [ "$#" -gt 0 ]; then
    mkdir "$repo/.node-loop"
    printf '%s' "$1" >"$repo/.node-loop/policy.md"
    git -C "$repo" add .node-loop/policy.md
    git -C "$repo" commit -q -m "policy"
  fi
  (cd "$repo" && NODE_LOOP_HOME="$home" "$SCRIPTS/run-init" "Path test goal" | tail -n 1)
}

# template_node <run-dir> <id>: a plan node file that is an unmodified copy of the node-spec template.
template_node() {
  cp "$TEMPLATE" "$1/nodes/$2.md"
}

# plain_node <run-dir> <id> <review-body>: a minimal plan node whose ## Review section holds the body.
plain_node() {
  printf '# %s: x\n\n## Fence\n\n- a\n\n## Acceptance\n\n- [ ] x - `true`\n\n## Review\n\n%s\n\n## Depends on\n\nnone\n' "$2" "$3" >"$1/nodes/$2.md"
}

# policy_out <args...>: run policy, set OUT (stdout) and RC; stderr lands in ERR.
policy_out() {
  RC=0
  OUT=$("$SCRIPTS/policy" "$@" 2>"$TMP_ROOT/policy.err") || RC=$?
  ERR=$(cat "$TMP_ROOT/policy.err")
}

test_direct_route_one_standard_node_skips_council() {
  local run
  run=$(start_run)
  assert_not_contains "$(cat "$run/meta.env")" POLICY
  policy_out plan "$run" direct
  assert_eq 0 "$RC" "plan exit"
  assert_eq "MODE=direct
MIN=direct" "$OUT" "policy plan"
  "$SCRIPTS/ledger" "$run" plan route mode=direct min=direct -- already scoped
  template_node "$run" 01-thing
  "$SCRIPTS/ledger" "$run" plan done nodes=1 waves=1
  "$SCRIPTS/ledger" "$run" 01-thing queued wave=1 deps=none
  policy_out review "$run" 01-thing
  assert_eq 0 "$RC" "review exit"
  assert_eq "LEVEL=standard
MIN=standard
REVIEWERS=1" "$OUT" "policy review"
  "$SCRIPTS/ledger" "$run" 01-thing depth level=standard min=standard reviewers=1
  policy_out council "$run"
  assert_eq 0 "$RC" "council exit"
  assert_eq skip "$OUT" "policy council"
  "$SCRIPTS/ledger" "$run" council skipped -- every plan node is standard
  assert_contains "$(cat "$run/ledger.md")" " plan route mode=direct min=direct"
  assert_contains "$(cat "$run/ledger.md")" " council skipped -- every plan node is standard"
}

test_direct_escalates_to_investigate() {
  local run routes
  run=$(start_run)
  policy_out plan "$run" direct
  assert_eq "MODE=direct
MIN=direct" "$OUT" "first route"
  "$SCRIPTS/ledger" "$run" plan route mode=direct min=direct -- already scoped
  # The planner yielded status escalate; the orchestrator re-routes.
  policy_out plan "$run" investigate
  assert_eq 0 "$RC" "plan exit"
  assert_eq "MODE=investigate
MIN=direct" "$OUT" "second route"
  "$SCRIPTS/ledger" "$run" plan route mode=investigate min=direct -- planner escalated: open question
  routes=$(grep -c ' plan route ' "$run/ledger.md")
  assert_eq 2 "$routes" "plan route lines"
  assert_contains "$(grep ' plan route ' "$run/ledger.md" | tail -n 1)" "mode=investigate min=direct"
}

test_investigate_without_code_skips_council() {
  local run sha
  run=$(start_run)
  policy_out plan "$run" investigate
  assert_eq "MODE=investigate
MIN=direct" "$OUT" "policy plan"
  "$SCRIPTS/ledger" "$run" plan route mode=investigate min=direct -- unknown cause
  "$SCRIPTS/ledger" "$run" plan done nodes=0 waves=0
  policy_out council "$run"
  assert_eq 0 "$RC" "council exit"
  assert_eq skip "$OUT" "no plan nodes"
  "$SCRIPTS/ledger" "$run" council skipped -- findings show no code change is needed
  "$SCRIPTS/ledger" "$run" plan approved
  RC=0
  "$SCRIPTS/ledger" "$run" run done 2>"$TMP_ROOT/done.err" || RC=$?
  assert_eq 1 "$RC" "run done before the checks line"
  assert_contains "$(cat "$TMP_ROOT/done.err")" "ledger: refused: unmet: required checks have not passed at"
  assert_not_contains "$(cat "$run/ledger.md")" " run done"
  sha=$(git -C "$(sed -n 's/^REPO=//p' "$run/meta.env")" rev-parse "$(sed -n 's/^RUN_BRANCH=//p' "$run/meta.env")")
  "$SCRIPTS/ledger" "$run" run checks "sha=$sha" failed=0
  "$SCRIPTS/ledger" "$run" run done
  assert_contains "$(cat "$run/ledger.md")" " run done"
  assert_contains "$(cat "$run/ledger.md")" " plan done nodes=0 waves=0"
  assert_contains "$(cat "$run/ledger.md")" " council skipped -- findings"
}

test_plan_route_clamped_by_floor() {
  local run
  run=$(start_run '## Planning

plan
')
  assert_contains "$(cat "$run/meta.env")" "POLICY=$run/policy.md"
  policy_out plan "$run" direct
  assert_eq 0 "$RC" "plan exit"
  assert_eq "MODE=plan
MIN=plan" "$OUT" "direct clamped up"
  "$SCRIPTS/ledger" "$run" plan route mode=plan min=plan -- floor raised direct to plan
  assert_contains "$(cat "$run/ledger.md")" " plan route mode=plan min=plan"
  policy_out plan "$run" investigate
  assert_eq "MODE=plan
MIN=plan" "$OUT" "investigate clamped up"
  policy_out plan "$run" plan
  assert_eq "MODE=plan
MIN=plan" "$OUT" "plan stays"
}

test_specialist_floor_requires_focus() {
  local run
  run=$(start_run '## Review

specialist
')
  plain_node "$run" 01-thing standard
  policy_out review "$run" 01-thing
  assert_eq 1 "$RC" "no focus under a specialist floor"
  [ -n "$ERR" ] || fail "expected a stderr message"
  plain_node "$run" 01-thing 'standard

- the public interface'
  policy_out review "$run" 01-thing
  assert_eq 0 "$RC" "review exit with focus"
  assert_eq "LEVEL=specialist
MIN=specialist
REVIEWERS=2
FOCUS=the public interface" "$OUT" "policy review"
  "$SCRIPTS/ledger" "$run" 01-thing depth level=specialist min=specialist reviewers=2
  policy_out council "$run"
  assert_eq skip "$OUT" "specialist does not run the council"
  "$SCRIPTS/ledger" "$run" council skipped -- no plan node is council
}

test_council_level_runs_council() {
  local run
  run=$(start_run)
  plain_node "$run" 01-thing 'council

- cross-plan-node behaviour'
  policy_out review "$run" 01-thing
  assert_eq 0 "$RC" "review exit"
  assert_eq "LEVEL=council
MIN=standard
REVIEWERS=2
FOCUS=cross-plan-node behaviour" "$OUT" "policy review"
  "$SCRIPTS/ledger" "$run" 01-thing depth level=council min=standard reviewers=2
  policy_out council "$run"
  assert_eq 0 "$RC" "council exit"
  assert_eq run "$OUT" "policy council"
  "$SCRIPTS/ledger" "$run" council start
  assert_contains "$(cat "$run/ledger.md")" " council start"
}

test_reviewer_escalation_runs_council() {
  local run
  run=$(start_run)
  template_node "$run" 01-thing
  policy_out review "$run" 01-thing
  assert_eq "LEVEL=standard
MIN=standard
REVIEWERS=1" "$OUT" "before escalation"
  policy_out council "$run"
  assert_eq skip "$OUT" "council before escalation"
  "$SCRIPTS/ledger" "$run" 01-thing escalate round=1 level=council -- irreversible user-visible change
  policy_out review "$run" 01-thing
  assert_eq 0 "$RC" "review exit"
  assert_eq "LEVEL=council
MIN=standard
REVIEWERS=2
FOCUS=irreversible user-visible change" "$OUT" "after escalation"
  "$SCRIPTS/ledger" "$run" 01-thing depth level=council min=standard reviewers=2
  policy_out council "$run"
  assert_eq run "$OUT" "council after escalation"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing escalate round=1 level=council -- irreversible"
}

test_template_review_default_is_standard() {
  local run
  run=$(start_run)
  template_node "$run" 01-thing
  policy_out review "$run" 01-thing
  assert_eq 0 "$RC" "review exit"
  assert_contains "$OUT" "LEVEL=standard"
  assert_contains "$OUT" "REVIEWERS=1"
  assert_not_contains "$OUT" "FOCUS="
}

run_tests
