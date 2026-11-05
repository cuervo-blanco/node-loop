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
  local run
  run=$(start_run)
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$run/brief.md"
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
  assert_eq 1 "$RC" "run done before finish"
  assert_contains "$(cat "$TMP_ROOT/done.err")" "ledger: refused: unmet: required checks have not passed at"
  assert_not_contains "$(cat "$run/ledger.md")" " run done"
  RC=0
  OUT=$("$SCRIPTS/finish" "$run" 2>"$TMP_ROOT/finish.err") || RC=$?
  assert_eq 0 "$RC" "finish exit"
  assert_contains "$OUT" "OUTCOME=done"
  assert_contains "$(cat "$run/ledger.md")" " run checks sha="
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

# ---- End-to-end flows: the orchestrator's chains over the real scripts ----

PASS_JSON='{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}'
FAIL_JSON='{"verdict":"fail","scope":{"creep":[],"shrink":[]},"findings":[{"severity":"major","claim":"x"}]}'

# meta_get <run-dir> <KEY>: print one meta.env value.
meta_get() {
  (
    # shellcheck disable=SC1091
    . "$1/meta.env"
    printf '%s\n' "${!2}"
  )
}

# write_brief <run-dir>: a brief whose ## Checks section holds one command, `true`.
write_brief() {
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$1/brief.md"
}

# task_commit <run-dir> <agent> <file>: commit <file> on omp/task/<agent> off RUN_BRANCH, then switch back to RUN_BRANCH.
task_commit() {
  local repo branch
  repo=$(meta_get "$1" REPO)
  branch=$(meta_get "$1" RUN_BRANCH)
  git -C "$repo" checkout -q -b "omp/task/$2" "$branch"
  printf 'change by %s\n' "$2" >"$repo/$3"
  git -C "$repo" add "$3"
  git -C "$repo" commit -q -m "work by $2"
  git -C "$repo" checkout -q "$branch"
}

# write_verdict <file> pass|fail: a reviewer verdict JSON.
write_verdict() {
  case "$2" in
    pass) printf '%s\n' "$PASS_JSON" >"$1" ;;
    fail) printf '%s\n' "$FAIL_JSON" >"$1" ;;
  esac
}

# land <run-dir> <id> <agent>: cherry-pick the task branch onto RUN_BRANCH as one `<id>: x` commit and log `merged`.
land() {
  local repo
  repo=$(meta_get "$1" REPO)
  git -C "$repo" cherry-pick --no-commit "omp/task/$3" >/dev/null
  git -C "$repo" commit -q -m "$2: x"
  "$SCRIPTS/ledger" "$1" "$2" merged commits=1
}

# ledger_rc <args...>: run ledger, set RC and ERR (stderr).
ledger_rc() {
  RC=0
  "$SCRIPTS/ledger" "$@" 2>"$TMP_ROOT/ledger.err" || RC=$?
  ERR=$(cat "$TMP_ROOT/ledger.err")
}

# route_and_queue <run-dir> <id>...: route, plan done, plan approved, then queue and set the depth of each plan node.
route_and_queue() {
  local run=$1 id
  shift
  "$SCRIPTS/ledger" "$run" plan route mode=direct min=direct -- already scoped
  "$SCRIPTS/ledger" "$run" plan done nodes=$# waves=1
  "$SCRIPTS/ledger" "$run" plan approved
  for id in "$@"; do
    "$SCRIPTS/ledger" "$run" "$id" queued wave=1 deps=none
    "$SCRIPTS/ledger" "$run" "$id" depth level=standard min=standard reviewers=1
  done
}

# review_round <run-dir> <id> <agent> <round> <pass|fail>: implement, commit on the task branch, package, review.
# The verdict is written before `review`.
review_round() {
  local run=$1 id=$2 agent=$3 round=$4
  "$SCRIPTS/ledger" "$run" "$id" implement round="$round" agent="$agent"
  task_commit "$run" "$agent" "$agent.txt"
  "$SCRIPTS/review-package" "$run" "$id" "$round" "$(meta_get "$run" RUN_BRANCH)" "omp/task/$agent" >/dev/null
  write_verdict "$run/reviews/$id-r$round.json" "$5"
  "$SCRIPTS/ledger" "$run" "$id" review round="$round"
}

# success_chain <run-dir> <id> <agent>: implement round 1 through merged, with a passing verdict.
success_chain() {
  review_round "$1" "$2" "$3" 1 pass
  "$SCRIPTS/ledger" "$1" "$2" pass round=1
  land "$1" "$2" "$3"
}

# finish_chain <run-dir>: council decision, then `finish`; sets OUT and RC.
finish_chain() {
  policy_out council "$1"
  assert_eq skip "$OUT" "policy council"
  "$SCRIPTS/ledger" "$1" council skipped -- every plan node is standard
  RC=0
  OUT=$("$SCRIPTS/finish" "$1" 2>"$TMP_ROOT/finish.err") || RC=$?
}

# last_line <file>: print the last line.
last_line() {
  awk 'END { print }' "$1"
}

test_success_one_plan_node_completes() {
  local run
  run=$(start_run)
  write_brief "$run"
  plain_node "$run" 01-thing standard
  route_and_queue "$run" 01-thing
  success_chain "$run" 01-thing impl-a
  assert_contains "$(cat "$run/ledger.md")" " 01-thing review round=1"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing pass round=1"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing merged commits=1"
  finish_chain "$run"
  assert_eq 0 "$RC" "finish exit"
  assert_contains "$OUT" "OUTCOME=done"
  assert_contains "$(cat "$run/ledger.md")" " council skipped"
  case "$(last_line "$run/ledger.md")" in
    *" run done") ;;
    *) fail "last ledger line is not run done: $(last_line "$run/ledger.md")" ;;
  esac
}

test_failure_rounds_exhausted_ends_incomplete() {
  local run
  run=$(start_run $'## Rounds\n\n2\n')
  write_brief "$run"
  plain_node "$run" 01-thing standard
  route_and_queue "$run" 01-thing
  review_round "$run" 01-thing impl-a 1 fail
  ledger_rc "$run" 01-thing pass round=1
  assert_eq 1 "$RC" "pass round 1 exit"
  assert_contains "$ERR" "ledger: refused: unmet:"
  "$SCRIPTS/ledger" "$run" 01-thing fail round=1 blockers=0 majors=1
  review_round "$run" 01-thing impl-b 2 fail
  ledger_rc "$run" 01-thing pass round=2
  assert_eq 1 "$RC" "pass round 2 exit"
  "$SCRIPTS/ledger" "$run" 01-thing fail round=2 blockers=0 majors=1
  ledger_rc "$run" 01-thing implement round=3 agent=impl-c
  assert_eq 1 "$RC" "implement round 3 exit"
  assert_contains "$ERR" "limit rounds"
  "$SCRIPTS/ledger" "$run" 01-thing blocked round=2 -- rounds exhausted
  finish_chain "$run"
  assert_eq 1 "$RC" "finish exit"
  assert_contains "$OUT" "OUTCOME=incomplete"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing fail round=1 blockers=0 majors=1"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing fail round=2 blockers=0 majors=1"
  assert_contains "$(cat "$run/ledger.md")" " 01-thing blocked round=2 -- rounds exhausted"
  assert_contains "$(cat "$run/ledger.md")" " council skipped"
  assert_contains "$(cat "$run/outcome.md")" "01-thing not integrated"
  case "$(last_line "$run/ledger.md")" in
    *" run incomplete reason=requirements "*) ;;
    *) fail "last ledger line is not run incomplete reason=requirements: $(last_line "$run/ledger.md")" ;;
  esac
}

test_elapsed_limit_then_resume_completes() {
  local run ledger_file n_incomplete n_resume
  run=$(start_run $'## Elapsed\n\n5\n')
  write_brief "$run"
  plain_node "$run" 01-thing standard
  route_and_queue "$run" 01-thing
  # Test setup: the session began long ago.
  ledger_file="$run/ledger.md"
  awk '$2 == "run" && $3 == "start" { $1 = "2020-01-01T00:00:00Z" } { print }' "$ledger_file" >"$ledger_file.new"
  mv "$ledger_file.new" "$ledger_file"
  ledger_rc "$run" 01-thing implement round=1 agent=impl-a
  assert_eq 1 "$RC" "implement exit"
  assert_contains "$ERR" "limit elapsed"
  "$SCRIPTS/ledger" "$run" run incomplete reason=elapsed -- elapsed limit reached
  "$SCRIPTS/ledger" "$run" run resume
  success_chain "$run" 01-thing impl-a
  finish_chain "$run"
  assert_eq 0 "$RC" "finish exit"
  assert_contains "$OUT" "OUTCOME=done"
  n_incomplete=$(awk '$2 == "run" && $3 == "incomplete" { print NR; exit }' "$ledger_file")
  n_resume=$(awk '$2 == "run" && $3 == "resume" { print NR; exit }' "$ledger_file")
  [ -n "$n_incomplete" ] && [ -n "$n_resume" ] && [ "$n_incomplete" -lt "$n_resume" ] || fail "run incomplete must precede run resume"
  assert_contains "$(cat "$ledger_file")" " run incomplete reason=elapsed"
  case "$(last_line "$ledger_file")" in
    *" run done") ;;
    *) fail "last ledger line is not run done: $(last_line "$ledger_file")" ;;
  esac
}

test_concurrency_limit_queues_dispatch() {
  local run
  run=$(start_run $'## Concurrency\n\n1\n')
  write_brief "$run"
  plain_node "$run" 01-first standard
  plain_node "$run" 02-second standard
  route_and_queue "$run" 01-first 02-second
  "$SCRIPTS/ledger" "$run" 01-first implement round=1 agent=impl-a
  ledger_rc "$run" 02-second implement round=1 agent=impl-b
  assert_eq 1 "$RC" "second implement exit"
  assert_contains "$ERR" "limit concurrency"
  assert_not_contains "$(cat "$run/ledger.md")" " 02-second implement"
  "$SCRIPTS/ledger" "$run" 01-first fail round=1 blockers=0 majors=1
  ledger_rc "$run" 02-second implement round=1 agent=impl-b
  assert_eq 0 "$RC" "second implement after fail"
  assert_contains "$(cat "$run/ledger.md")" " 02-second implement round=1 agent=impl-b"
}

test_requirements_incomplete_then_fix_plan_node_completes() {
  local run ledger_file
  run=$(start_run)
  ledger_file="$run/ledger.md"
  printf '# Brief\n\n## Checks\n\n- `test -f fixed.txt`\n' >"$run/brief.md"
  plain_node "$run" 01-thing standard
  route_and_queue "$run" 01-thing
  success_chain "$run" 01-thing impl-a
  finish_chain "$run"
  assert_eq 1 "$RC" "first finish exit"
  assert_contains "$OUT" "OUTCOME=incomplete"
  case "$(last_line "$ledger_file")" in
    *" run incomplete reason=requirements "*) ;;
    *) fail "last ledger line is not run incomplete reason=requirements: $(last_line "$ledger_file")" ;;
  esac
  # Recovery goes through a plan revision and a fix plan node, never a commit made by hand on RUN_BRANCH.
  "$SCRIPTS/ledger" "$run" run resume
  "$SCRIPTS/ledger" "$run" plan revised -- add the missing fixed.txt
  plain_node "$run" 02-fix standard
  "$SCRIPTS/ledger" "$run" plan done nodes=1 waves=1
  "$SCRIPTS/ledger" "$run" plan approved
  "$SCRIPTS/ledger" "$run" 02-fix queued wave=1 deps=none
  "$SCRIPTS/ledger" "$run" 02-fix depth level=standard min=standard reviewers=1
  # The agent name is the file the task commit writes: fixed.txt.
  success_chain "$run" 02-fix fixed
  finish_chain "$run"
  assert_eq 0 "$RC" "second finish exit"
  assert_contains "$OUT" "OUTCOME=done"
  case "$(last_line "$ledger_file")" in
    *" run done") ;;
    *) fail "last ledger line is not run done: $(last_line "$ledger_file")" ;;
  esac
}

run_tests
