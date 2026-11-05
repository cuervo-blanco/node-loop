#!/usr/bin/env bash
# Tests for scripts/finish: each required check runs in its own fresh clone at the final RUN_BRANCH revision.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# new_run <run-branch> <checks-body>: print a run dir for a fresh repo (meta.env, brief.md, empty ledger).
# REPO is left on `main`; RUN_BRANCH is created from it when it is not `main`.
new_run() {
  local repo d base
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  [ "$1" = main ] || git -C "$repo" branch "$1"
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=%s\nBASE_SHA=%s\n' "$repo" "$1" "$base" >"$d/meta.env"
  printf '# Brief\n\n## Checks\n\n%s\n' "$2" >"$d/brief.md"
  : >"$d/ledger.md"
  printf '%s\n' "$d"
}

# repo_of <run-dir>: print REPO from meta.env.
repo_of() {
  sed -n 's/^REPO=//p' "$1/meta.env"
}

# plan_done <run-dir>: log the decisions a finished plan phase leaves.
plan_done() {
  "$SCRIPTS/ledger" "$1" plan approved
  "$SCRIPTS/ledger" "$1" council skipped -- no code
}

# run_finish <run-dir>: set OUT (stdout), ERR and RC; never fails the caller.
run_finish() {
  RC=0
  OUT=$("$SCRIPTS/finish" "$1" 2>"$ERR_FILE") || RC=$?
  ERR=$(cat "$ERR_FILE")
}
ERR_FILE=$(new_tmp)/err

# assert_repo_untouched <run-dir>: one worktree entry and a clean status in the target repo.
assert_repo_untouched() {
  local repo
  repo=$(repo_of "$1")
  assert_eq 1 "$(git -C "$repo" worktree list | wc -l | tr -d '[:space:]')" "worktree entries"
  assert_eq "" "$(git -C "$repo" status --porcelain)" "repo status"
}

# last_lines <run-dir> <n>: the last n ledger lines without their timestamps.
last_lines() {
  tail -n "$2" "$1/ledger.md" | cut -d' ' -f2-
}

test_zero_plan_nodes_ends_done() {
  local d sha
  d=$(new_run main '- `true`')
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$OUT" "stdout"
  assert_eq "run checks sha=$sha failed=0
run done" "$(last_lines "$d" 2)" "ledger tail"
  assert_eq "done
Checks log: checks/$sha.md" "$(cat "$d/outcome.md")" "outcome.md"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ true' "checks log"
  assert_repo_untouched "$d"
}

test_failing_check_ends_incomplete() {
  local d sha
  d=$(new_run main '- `echo boom-output; false`')
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check failed: echo boom-output; false (brief)" "reason"
  assert_contains "$OUT" "unmet: required checks have not passed at ${sha:0:7}" "gate reason"
  assert_eq "OUTCOME=incomplete" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
  assert_contains "$(last_lines "$d" 2)" "run checks sha=$sha failed=1" "checks line"
  assert_contains "$(last_lines "$d" 1)" "run incomplete reason=requirements -- unmet: check failed: echo boom-output; false (brief)" "incomplete line"
  assert_eq "incomplete" "$(sed -n '1p' "$d/outcome.md")" "outcome.md line 1"
  assert_contains "$(cat "$d/outcome.md")" "- unmet: check failed: echo boom-output; false (brief)" "outcome reason"
  assert_contains "$(cat "$d/checks/$sha.md")" "boom-output" "log keeps the output"
  assert_contains "$(cat "$d/checks/$sha.md")" "exit 1" "log keeps the exit code"
  assert_repo_untouched "$d"
}

test_brief_without_check_command_exits_2() {
  local d before
  d=$(new_run main 'run the suite somehow')
  plan_done "$d"
  before=$(cat "$d/ledger.md")
  run_finish "$d"
  assert_eq 2 "$RC" "exit"
  assert_eq "finish: brief.md has no command under ## Checks" "$ERR" "stderr"
  assert_eq "$before" "$(cat "$d/ledger.md")" "ledger unchanged"
  [ ! -e "$d/outcome.md" ] || fail "outcome.md written"
  assert_repo_untouched "$d"
}

test_check_modifying_tracked_file_fails() {
  local d sha repo
  d=$(new_run main '- `printf fixed > README.md`
- `test "$(cat README.md)" = fixed`')
  repo=$(repo_of "$d")
  printf 'original\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m readme
  plan_done "$d"
  sha=$(git -C "$repo" rev-parse main)
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check modified tracked files: printf fixed > README.md (brief)" "modified reason"
  assert_contains "$OUT" "unmet: check failed: test \"\$(cat README.md)\" = fixed (brief)" "later check runs on the recorded revision"
  assert_eq "OUTCOME=incomplete" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
  assert_contains "$(cat "$d/checks/$sha.md")" "check modified tracked files" "log"
  assert_contains "$(last_lines "$d" 2)" "run checks sha=$sha failed=2" "checks line"
  assert_eq "original" "$(git -C "$repo" show "$sha:README.md")" "recorded revision untouched"
  assert_repo_untouched "$d"
}

test_skip_worktree_edit_is_failed() {
  local d repo
  d=$(new_run main '- `git update-index --skip-worktree README.md; printf fixed > README.md`
- `test "$(cat README.md)" = fixed`')
  repo=$(repo_of "$d")
  printf 'original\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m readme
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check modified tracked files: git update-index --skip-worktree README.md; printf fixed > README.md (brief)" "hidden edit detected"
  assert_contains "$OUT" "unmet: check failed: test \"\$(cat README.md)\" = fixed (brief)" "later check sees the recorded file"
}

test_replace_ref_does_not_hide_edit() {
  local d
  d=$(new_run main '- `printf fixed >f.txt; git add f.txt; c=$(git commit-tree "$(git write-tree)" -m x); git replace HEAD "$c"; git reset -q --hard HEAD`
- `test "$(cat f.txt)" = fixed`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check failed: test \"\$(cat f.txt)\" = fixed (brief)" "later check does not see the replaced content"
}

test_sparse_checkout_does_not_reach_next_check() {
  local d
  d=$(new_run main '- `git sparse-checkout set --no-cone /nothing/ >/dev/null 2>&1`
- `test -f README.md`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_not_contains "$OUT" "unmet: check failed: test -f README.md" "later check sees README.md"
  assert_contains "$(cat "$d/checks/$(git -C "$(repo_of "$d")" rev-parse main).md")" 'exit 0' "later check passed"
}

test_each_check_gets_fresh_clone() {
  local d repo sha
  d=$(new_run main '- `printf fixed > README.md`
- `test "$(cat README.md)" = original`')
  repo=$(repo_of "$d")
  printf 'original\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m readme
  plan_done "$d"
  sha=$(git -C "$repo" rev-parse main)
  run_finish "$d"
  assert_contains "$(grep -A1 -F '$ test "$(cat README.md)" = original' "$d/checks/$sha.md")" "exit 0" "second command ran on the recorded content"
}

test_check_cannot_touch_repo_git() {
  local d repo before after
  d=$(new_run main '- `git checkout -q -b other && git config user.name hacker && git config user.email h@x && git replace HEAD "$(git commit-tree "HEAD^{tree}" -m x)" && git branch -f main other && git tag t1 && test "$(git rev-parse --abbrev-ref HEAD)" = other`
- `true`')
  repo=$(repo_of "$d")
  git -C "$repo" branch side
  plan_done "$d"
  snap() { { git -C "$repo" for-each-ref; git -C "$repo" symbolic-ref HEAD; cat "$repo/.git/config"; } | cksum; }
  before=$(snap)
  run_finish "$d"
  after=$(snap)
  assert_eq "$before" "$after" "refs, HEAD and config of REPO"
  assert_eq "" "$(git -C "$repo" for-each-ref refs/replace)" "no replace ref"
  assert_contains "$(cat "$d"/checks/*.md)" "$(printf '$ git checkout -q -b other')" "hostile command logged"
  assert_contains "$(cat "$d"/checks/*.md)" "HEAD is not the recorded revision" "the whole hostile chain ran; HEAD move detected"
}

test_check_cannot_redirect_inspection_into_repo() {
  local d repo before after
  d=$(new_run main '- `p=$PWD; cd ..; rm -rf "$p"; ln -s "$OLDPWD_REPO" "$p"`
- `true`')
  repo=$(repo_of "$d")
  plan_done "$d"
  snap() { { cat "$repo/.git/config"; ls "$repo/.git/info" 2>/dev/null; } | cksum; }
  before=$(snap)
  OLDPWD_REPO=$repo run_finish "$d"
  after=$(snap)
  assert_eq "$before" "$after" "REPO config and info"
  assert_contains "$OUT" "unmet: check modified tracked files" "swapped clone is failed"
}

test_undeletable_clone_does_not_abort_finish() {
  local d
  d=$(new_run main '- `mkdir ro && touch ro/f && chmod a-w ro`
- `true`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
}

test_global_git_config_does_not_fail_untouched_clone() {
  local d
  d=$(new_run main '- `true`')
  plan_done "$d"
  printf '[core]\n\tautocrlf = true\n' >"$d/gitconfig"
  RC=0
  OUT=$(GIT_CONFIG_GLOBAL="$d/gitconfig" "$SCRIPTS/finish" "$d" 2>"$ERR_FILE") || RC=$?
  assert_eq 0 "$RC" "exit"
}

test_leftover_own_clone_write_does_not_reach_next_check() {
  local d repo
  d=$(new_run main '- `p=$PWD; echo "$p" >> "$PWDLOG"; (sleep 1; printf fixed > "$p/README.md"; sleep 2; printf "original\n" > "$p/README.md") >/dev/null 2>&1 </dev/null &`
- `echo "$PWD" >> "$PWDLOG"; sleep 2; test "$(cat README.md)" = original`')
  repo=$(repo_of "$d")
  printf 'original\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m readme
  plan_done "$d"
  PWDLOG="$d/pwdlog"
  export PWDLOG
  run_finish "$d"
  unset PWDLOG
  assert_not_contains "$OUT" "unmet: check failed" "second check ran on the recorded content"
  assert_not_contains "$OUT" "modified tracked files" "no check modified tracked files"
  assert_eq 2 "$(sort -u "$d/pwdlog" | wc -l | tr -d ' ')" "each check ran in a clone of its own"
  assert_eq "" "$(while read -r p; do [ ! -e "$p" ] || echo "$p"; done <"$d/pwdlog")" "clones are deleted"
}

test_filter_cannot_hide_modification() {
  local d repo
  d=$(new_run main '- `git config filter.e.clean "sed s/fixedxxx/original/"; git config filter.e.smudge cat; echo "README.md filter=e" >> "$(git rev-parse --git-common-dir)/info/attributes"; printf fixedxxx > README.md`
- `test "$(cat README.md)" = original`')
  repo=$(repo_of "$d")
  printf 'original\n' >"$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m readme
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check modified tracked files: git config filter.e.clean" "hidden edit detected"
}

test_non_utf8_check_output() {
  local d
  d=$(new_run main '- `printf "\377\n"`
- `true`')
  plan_done "$d"
  RC=0
  OUT=$(LC_ALL=en_US.UTF-8 "$SCRIPTS/finish" "$d" 2>"$ERR_FILE") || RC=$?
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
  assert_eq 2 "$(grep -c '^exit 0$' "$d"/checks/*.md)" "both commands logged"
}

test_output_fences_do_not_break_the_log() {
  local d
  d=$(new_run main '- `printf "\140\140\140\n"`
- `true`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
}

test_removed_clone_fails_the_check() {
  local d
  d=$(new_run main '- `cd ..; rm -rf clone`
- `true`')
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_contains "$OUT" "unmet: check modified tracked files: cd ..; rm -rf clone (brief)" "a check that removes its clone counts as failed"
}

test_default_remote_name_config_does_not_break_the_clone() {
  local d
  d=$(new_run main '- `true`')
  plan_done "$d"
  printf '[clone]\n\tdefaultRemoteName = upstream\n' >"$d/gitconfig"
  RC=0
  OUT=$(GIT_CONFIG_GLOBAL="$d/gitconfig" "$SCRIPTS/finish" "$d" 2>"$ERR_FILE") || RC=$?
  assert_eq 0 "$RC" "exit"
}

test_acceptance_runs_in_a_clone_at_run_branch_head() {
  local d repo sha
  d=$(new_run run '- `true`')
  repo=$(repo_of "$d")
  git -C "$repo" checkout -q run
  printf 'x\n' >"$repo/only-on-run.txt"
  git -C "$repo" add only-on-run.txt
  git -C "$repo" commit -q -m "01-a: goal"
  git -C "$repo" checkout -q main
  sha=$(git -C "$repo" rev-parse run)
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] runs in a clone - `test -e .git && test -f only-on-run.txt && touch leaked.flag`\n- [ ] no command here\n- [ ] dup - `true`\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  run_finish "$d"
  assert_eq 1 "$RC" "exit (plan node not merged)"
  assert_contains "$OUT" "unmet: 01-a not integrated (last event: none)" "gate reason"
  assert_not_contains "$OUT" "check failed" "no command failed"
  assert_contains "$(last_lines "$d" 3)" "run checks sha=$sha failed=0" "checks line"
  assert_contains "$(cat "$d/checks/$sha.md")" '## 01-a acceptance' "source"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ test -e .git && test -f only-on-run.txt && touch leaked.flag' "command"
  assert_eq 1 "$(grep -c '^\$ true$' "$d/checks/$sha.md")" "duplicate ran once"
  [ ! -e "$repo/leaked.flag" ] || fail "command ran in REPO"
  assert_repo_untouched "$d"
}

test_routed_specialist_verify_command_is_run() {
  local d sha
  d=$(new_run main '- `true`')
  mkdir "$d/specialists"
  printf '# spec: s\n\n## Responsibilities\n\nx\n\n## Owns\n\n- a\n\n## Verify\n\n- `echo verify-ran`\n' >"$d/specialists/spec.md"
  printf 'SPECIALISTS=%s\n' "$d/specialists" >>"$d/meta.env"
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `true`\n\n## Specialist\n\nspec\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_contains "$(cat "$d/checks/$sha.md")" '## 01-a verify' "source"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ echo verify-ran' "verify command"
  assert_contains "$(cat "$d/checks/$sha.md")" 'verify-ran' "verify output"
  assert_repo_untouched "$d"
}

test_unroutable_specialist_exits_2() {
  local d before
  d=$(new_run main '- `true`')
  printf '# 01-a: x\n\n## Acceptance\n\n- [ ] x - `true`\n\n## Specialist\n\nspec\n' >"$d/nodes/01-a.md"
  plan_done "$d"
  before=$(cat "$d/ledger.md")
  run_finish "$d"
  assert_eq 2 "$RC" "exit"
  assert_eq "$before" "$(cat "$d/ledger.md")" "ledger unchanged"
  assert_repo_untouched "$d"
}

test_missing_run_dir_is_usage_error() {
  run_finish "$TMP_ROOT/nope"
  assert_eq 2 "$RC" "exit"
  assert_contains "$ERR" "finish: run dir not found" "stderr"
}

test_acceptance_command_parsing() {
  local repo d base work sha log
  repo=$(make_repo)
  d=$(new_tmp)
  mkdir "$d/nodes" "$d/reviews"
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q -b work
  printf 'one\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  git -C "$repo" commit -q -m wip
  work=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" checkout -q -b run "$base"
  printf 'one\n' >"$repo/a.txt"
  git -C "$repo" add a.txt
  git -C "$repo" commit -q -m "01-a: goal"
  sha=$(git -C "$repo" rev-parse run)
  printf 'REPO=%s\nBASE_BRANCH=main\nRUN_BRANCH=run\nBASE_SHA=%s\n' "$repo" "$base" >"$d/meta.env"
  printf '# Brief\n\n## Checks\n\n- `true`\n' >"$d/brief.md"
  cat >"$d/nodes/01-a.md" <<'EOF'
# 01-a: x

## Acceptance

- [ ] no new public export in `src/index.ts`
- [ ] count - `test "$(printf 'a`b' | wc -c | tr -d ' ')" = 3`

## Review

standard
EOF
  printf '# Review package\n\n- Round: 1\n- Range: main..work (%s..%s)\n' "$base" "$work" >"$d/reviews/01-a-r1.md"
  printf '{"verdict":"pass","scope":{"creep":[],"shrink":[]},"findings":[]}\n' >"$d/reviews/01-a-r1.json"
  : >"$d/ledger.md"
  printf '2026-01-01T00:00:00Z %s\n' "plan approved" "01-a queued wave=1 deps=none" "01-a implement round=1 agent=x" \
    "01-a review round=1" "01-a pass round=1" "01-a merged commits=1" "council skipped -- standard" >>"$d/ledger.md"
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$OUT" "stdout"
  log=$(cat "$d/checks/$sha.md")
  assert_contains "$log" "$(printf '$ test "$(printf '"'"'a`b'"'"' | wc -c | tr -d '"'"' '"'"')" = 3')" "whole command logged"
  assert_not_contains "$log" 'src/index.ts' "diff-judged item is no command"
}

test_checks_item_forms() {
  local d sha log brief
  brief='- `test "$(printf '"'"'a`b'"'"' | wc -c | tr -d '"'"' '"'"')" = 3`'
  brief="$brief"$'\n''- `test "$(printf '"'"'| `x` |\n'"'"' | grep -cE '"'"'^\| `(x|y)` \|'"'"')" = 1`'
  brief="$brief"$'\n''- ``echo dbl-ran``'
  d=$(new_run main "$brief")
  cat >"$d/nodes/01-a.md" <<'EOF'
# 01-a: x

## Acceptance

- [ ] severity `false` (judged from the diff)
- [x] checked item - `echo checked-ran`
- [ ] `ruled` and `run:blocked` are gone from the grammar - `! grep -nE 'ruled|run:blocked' /dev/null`
- [ ] `finish` contains no `reset --hard`
- [ ] `finish` contains no `reset --hard` - `! grep -q 'reset --hard' /dev/null`
- [ ] `echo whole-acceptance-span`
- [ ] `echo a` and `echo b` and `echo c`
EOF
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_not_contains "$OUT" "check failed" "prose item is no command"
  log=$(cat "$d/checks/$sha.md")
  assert_contains "$log" "$(printf '$ test "$(printf '"'"'a`b'"'"' | wc -c | tr -d '"'"' '"'"')" = 3')" "single-span brief item collected whole"
  assert_contains "$log" "$(printf '$ test "$(printf '"'"'| `x` |\\n'"'"' | grep -cE '"'"'^\\| `(x|y)` \\|'"'"')" = 1')" "even-backtick brief item collected whole"
  assert_contains "$log" '$ echo dbl-ran' "double-backtick brief item drops both delimiters"
  assert_not_contains "$log" 'whole-acceptance-span' "separator-less acceptance span is diff-judged"
  assert_not_contains "$log" '$ echo a` and' "several-span acceptance item is no command"
  assert_contains "$log" '$ echo checked-ran' "checkbox item collected"
  assert_not_contains "$log" '$ false' "span before prose is skipped"
  assert_contains "$log" "$(printf '$ ! grep -nE '"'"'ruled|run:blocked'"'"' /dev/null')" "statement opening with a span: command after the separator"
  assert_contains "$log" "$(printf '$ ! grep -q '"'"'reset --hard'"'"' /dev/null')" "statement holding spans: command after the last separator"
  assert_not_contains "$log" '$ finish` contains' "several-span item without separator is no command"
  assert_not_contains "$log" 'gone from the grammar' "statement text is not a command"
}

test_checks_plain_items_required() {
  local d sha
  d=$(new_run main '- `true`
- false
- run `false` here')
  plan_done "$d"
  sha=$(git -C "$(repo_of "$d")" rev-parse main)
  run_finish "$d"
  assert_eq 1 "$RC" "exit"
  assert_eq "OUTCOME=incomplete" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ false' "plain item run as written"
  assert_contains "$(cat "$d/checks/$sha.md")" '$ run `false` here' "item with a span in prose run as written"
}

test_clone_has_repo_branches() {
  local d repo main_sha other_sha
  d=$(new_run run '- placeholder')
  repo=$(repo_of "$d")
  main_sha=$(git -C "$repo" rev-parse main)
  other_sha=$(git -C "$repo" commit-tree "main^{tree}" -p main -m other)
  git -C "$repo" update-ref refs/heads/other "$other_sha"
  git -C "$repo" checkout -q run
  printf '# Brief\n\n## Checks\n\n%s\n' '- `git log --oneline main..HEAD`
- `test "$(git rev-parse refs/heads/main)" = '"$main_sha"'`
- `test "$(git rev-parse refs/heads/other)" = '"$other_sha"'`
- `test "$(git remote | wc -l | tr -d " ")" = 0 && test ! -e .git/logs && test ! -e .git/FETCH_HEAD && ! grep -rqF "'"$repo"'" .git`' >"$d/brief.md"
  plan_done "$d"
  run_finish "$d"
  assert_eq 0 "$RC" "exit"
  assert_eq "OUTCOME=done" "$(printf '%s\n' "$OUT" | tail -n 1)" "last stdout line"
}

run_tests
