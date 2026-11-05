# Resuming a node-loop run

Read by the orchestrator at `SKILL.md` step 2 when the user asks to resume.
The ledger is the only state you trust; files and branches confirm it.

## 1. Pick the run

Use the run dir the user named.
Otherwise take the newest `ledger.md` under `${NODE_LOOP_HOME:-$HOME/.omp/node-loop}/<repo-slug>/*/`, where `<repo-slug>` is the basename of `git rev-parse --show-toplevel`.
Show the user the run id, the first line of `goal.md` and the last ledger line.
A ledger ending in `run done` has nothing to resume: give the `report.md` path and stop. A ledger ending in `run incomplete` resumes: the run stopped for a reason (`reason=elapsed` or `reason=requirements`), and step 3 replays it.

Done when `RUN` is set and the user has seen which run resumes.

## 2. Restore the checkout

`source "$RUN/meta.env"`, then `git checkout "$RUN_BRANCH"` in `REPO`.
A dirty working tree stops the resume: show `git status --short` and let the user decide.

Done when `RUN_BRANCH` is checked out with a clean tree.

Then run `scripts/ledger "$RUN" run resume`. The elapsed clock (`## Elapsed` in `policy limits`) restarts only when this `run resume` directly follows a `run incomplete` (among `run` lines); a `run resume` at any other point keeps the running session's clock. `run resume` has no gate, so exit 1 does not occur; exit 2 means the ledger lock could not be taken in 30 seconds, usually a stale `.ledger.lock` directory left by a killed session: show the message and stop, and let the user decide whether to remove `$RUN/.ledger.lock` once no other session is running. Read the `run` row of step 3 from the ledger's last `run` line before this `run resume`.

## 3. Replay the ledger

The last ledger line per subject gives its next action.
Agents from the previous session are gone; every re-dispatch is a fresh agent whose name carries a `b` suffix (`Impl02r2b`), because the old `omp/task/<name>` branches still exist.

| Subject | Last event | Next action |
|---|---|---|
| run | `incomplete reason=elapsed` | replay the subjects below as usual; the elapsed clock restarted at `run resume` |
| run | `incomplete reason=requirements` | read `outcome.md` for the unmet items and replay the subjects below. Once everything queued has landed, run `SKILL.md` step 11 again (`scripts/finish "$RUN"`). The unmet items are fixed through a change-request path, never a commit made by hand on `RUN_BRANCH` (`complete done` refuses such a commit for good): log `plan revised`, dispatch a fresh planner with `PLAN_FEEDBACK` set to the unmet lines of `outcome.md` (`SKILL.md` step 4), land the new plan nodes, then steps 10 and 11 |
| plan | none | step 3: pick the route, `policy plan`, log `plan route` |
| plan | `route` | `scout` has no line: for `mode=direct`, step 4 from the dispatch with no `SCOUTS`; otherwise step 3, keeping existing `scout/*.md` files and dispatching only the missing areas. A later `route` line (planner escalated) restarts scouts for the new mode |
| scout | `start` | `SKILL.md` step 3; keep existing `scout/*.md` files and dispatch only the missing areas |
| scout | `done` | step 4 from the dispatch, with the last `route` line's `mode` as `MODE` |
| plan | `start` | step 4 from the dispatch |
| plan | `done` or `revised` | step 4: post `plan.md`, log `plan approved`, queue the plan nodes (with `depth` lines); `done nodes=0` goes straight to step 10 |
| plan | `approved` | write any missing `queued` lines, then waves |
| plan node | `queued` | if no `depth` line follows it, run `scripts/policy review "$RUN" <id>` and log `depth`; then step 5 in its wave |
| plan node | `implement round=K agent=A` | if `omp/task/A` has commits beyond its merge-base with `RUN_BRANCH`, step 6 from item 1 with that branch (the gates in item 2 run again); otherwise log `implement round=K agent=<new name>` and re-dispatch round K |
| plan node | `review round=K` | `BASE` and `HEAD` come from the `- Range:` line of `reviews/<id>-rK.md` (`grep -m1`); run `scripts/policy review "$RUN" <id>` for the focus list `FOCUS=F1..Fm`. The round's reviewers are the primary plus one focus reviewer per `F1..Fm` (file `-f<N>`, N = position), whether the focus came from the plan node, the user or an earlier escalation. Every reviewer with a saved `reviews/<id>-rK.json` or `reviews/<id>-rK-f<N>.json` is done. First, before dispatching anything, run step 6 item 8 on every saved verdict: for each `escalate.level` not `none` that has no matching `escalate round=K` line, log it (every escalation is logged; the cap limits dispatch only), then re-run `policy review` (the focus list may have grown) and log `depth`. Then count the `escalate round=K` lines after the `review` line and apply the escalation cap (step 6 item 9) as on a first run, before any dispatch: 3 or more, dispatch no focus reviewer, stop the plan node and ask the user whether to dispatch the remaining focuses (without that answer the plan node is `blocked`). At most 2: redispatch (step 6 item 7, `LEVEL=<LEVEL>`, fresh names with a `b` suffix) the reviewers whose verdict file is missing, each on its package: the primary on `reviews/<id>-rK.md`, a focus reviewer on its copy `reviews/<id>-rK-f<N>.md`, made again from the base file `reviews/<id>-rK-base.md` when missing, never from `reviews/<id>-rK.md`, which holds other reviewers' sections (the base file is made before any reviewer runs, so when it is missing no reviewer started: step 6 item 6 makes it); apply item 8 to their outputs and repeat this count, so the round goes on with all verdicts only when every focus has one. The primary is always redispatched when its verdict is missing, since it is not an escalation focus. When no package exists, step 6 item 5 |
| plan node | `pass` | an `escalate` line after the `pass` line (a user escalation of a passed plan node): run `scripts/policy review "$RUN" <id>`, write the missing `depth` line, and run the step 6 item 9 gate for round K of the `pass` line (dispatch every `FOCUS=` without a verdict file, with the escalation cap) before landing; a failing verdict is logged as `fail` and goes to step 8, and nothing lands. With no such `escalate` line or once every focus has a verdict: if the lines of `git log --format=%s "$BASE_SHA..$RUN_BRANCH"` starting `<id>: ` number no more than the plan node's `merged` lines in the ledger (a rework after a landed escalation lands a further commit), run step 7 from item 2; otherwise finish the missing step 7 items 4 and 5 |
| plan node | `fail` or `fence` | step 8, findings key from the ledger line: `fence` text → `FENCE_VIOLATIONS`; `fail` text `cherry-pick conflict: <paths>` → `CONFLICT_PATHS`; `fail` text `empty diff` → none; any other `fail` → `PREV_VERDICT`, the comma-joined paths of the existing `reviews/<id>-rK.json` and `reviews/<id>-rK-f<N>.json` files whose recomputed verdict fails; when the last event before this `fail` line (ignoring `depth` and `escalate`) is `merged`, it is a landed-review fail: use step 8's landed-review bullet, with no `PREV_PATCH`; the re-dispatch reroutes with `scripts/specialists route` |
| plan node | `depth` | nothing new; it is the plan node's level record. Act on the last line that is neither `depth` nor `escalate` (`queued` means step 5, `review round=K` the review row), after the `escalate` row's check |
| plan node | `escalate round=K level=L` | re-run `scripts/policy review "$RUN" <id>` and write the missing `depth` line (steps 4 and 6 item 8); then act on the plan node's last line that is neither `depth` nor `escalate`, never as a fresh `queued`: the new focus joins the next reviewer dispatch, the pending one of a `review round=K`, or the gate before landing for `pass`, or the landed review for `merged` (those two rows) |
| plan node | `merged` | first, for every saved verdict file of round K (`reviews/<id>-rK.json`, `-rK-f<N>.json`) whose `escalate.level` is not `none` and whose focus has no `escalate` line after the plan node's last `review` line, log that `escalate` line (a landed reviewer's escalation saved before an interruption; escalations from before the merge were all logged by step 6 item 8). Then, when an `escalate` line follows the `merged` line, run `scripts/policy review "$RUN" <id>`, write the missing `depth` line, then for each `FOCUS=` of the round K of the plan node's last `review` line: without a verdict file, run the landed review of step 6 item 8 (a focus reviewer over the landed commit) and save its verdict; holding a verdict file, recompute it. The escalation cap of step 6 item 9 applies to these dispatches too: with 3 or more `escalate round=K` lines after the `review` line, dispatch nothing and ask the user. Any failing verdict among them (blocker, major, `scope.creep` or `scope.shrink`) is a landed-review fail: log `fail` (step 6 item 8) and go to step 8's landed-review bullet, with no `PREV_PATCH`; the round K that merged had passed, so a failing verdict file for it can only come from a landed review. This finishes before step 10. With no `escalate` line after `merged`, or every focus holding a passing verdict: nothing |
| plan node | `blocked` | read the `blocked` line's text. When it is `rounds exhausted` and `scripts/policy limits "$RUN"` now gives `ROUNDS` greater than K (a human raised `## Rounds` in `$RUN/policy.md`), kick back with round K+1 (step 8, findings key from the plan node's last `fail` or `fence` line). Every other `blocked` line (`escalation cap`, or `<first concern>` of an implementer `status: blocked`) needs the user's decision as in step 9, whatever `ROUNDS` is; ask the user, never kick back. Its dependants wait |
| council | none, `start` or `verify` | step 10: ask `scripts/policy council "$RUN"` again; `skip` logs `council skipped`, `run` dispatches a fresh chair |
| council | `skipped` | step 11 |
| council | `done` | a refused chair leaves `council/verdict.md` with only the refusal text under `## Verdict` and no ledger line, so the last `council` line can be a stale `done`. When the last `council` line is `done` and `council/verdict.md` has no fix plan nodes and a `## Verdict` carrying `limit elapsed`: the clock restarted at `run resume`, so ask `scripts/policy council "$RUN"` and dispatch a fresh chair (it moves the old `council/` files into `council/run-<n>/`) instead of step 10's `limit elapsed` handling. When it carries `limit councils`: count the `council done` lines (the gate counts those, not `council start` lines, which an interrupted chair leaves extra); if `scripts/policy limits "$RUN"` now gives `COUNCILS` greater than that count (a human raised `## Councils` in `$RUN/policy.md`), dispatch a fresh chair, else step 11. Any other `done`: step 10 verdict handling, or step 11 once `## Councils` council runs (default 2) are done |

When meta.env sets `SPECIALISTS`, every re-dispatch of an implementer or reviewer reroutes the plan node with `scripts/specialists route "$RUN" <id>` and passes `SPECIALIST` (and the implementer's per-item `model`) exactly as steps 5 and 6 do; a chair re-dispatch passes `SPECIALISTS`, and `POLICY` when meta.env sets it.
A run whose meta.env has no `SPECIALISTS` resumes unchanged; a run without a `POLICY` key reads `$RUN/policy.md` when that file exists, else uses the lowest floors and default limits, as the scripts do.
When a ledger refusal `round order:` follows a replayed `implement` or `pass` (the ledger line you derived disagrees with the plan node's ledger lines), re-read the ledger: the reason names the round the gate expects. The gate expects round K again for `implement` only when the last event is `implement` and a `run resume` line follows that `implement` line (the `implement` row above, once per resume); after that re-dispatch is logged, another `implement` of the same round is refused. After a `review` line, and after an `implement` with no later `run resume`, the gate expects round R+1 for `implement` (counted against `## Rounds`), with no `fail` line needed first; otherwise log the round the reason names. Never edit `ledger.md`.

Done when every subject has its next action written down.

## 4. Rebuild the todo list

`init` the full list from the replay, following the route: `Scout` only when the ledger has a `scout` line (a `plan route mode=direct` with no `scout` lines means `Scout` is dropped), `Plan`, one `Wave W` phase per wave with `<id>: <state>` items, `Council` unless the ledger shows `council skipped` (then dropped), `Finish`.
Then mark finished phases and merged items `done` and blocked items `block`.

Done when the todo list matches the ledger; continue at the earliest next action from step 3.
