# Resuming a node-loop run

Read by the orchestrator at `SKILL.md` step 2 when the user asks to resume.
The ledger is the only state you trust; files and branches confirm it.

## 1. Pick the run

Use the run dir the user named.
Otherwise take the newest `ledger.md` under `${NODE_LOOP_HOME:-$HOME/.omp/node-loop}/<repo-slug>/*/`, where `<repo-slug>` is the basename of `git rev-parse --show-toplevel`.
Show the user the run id, the first line of `goal.md` and the last ledger line.
A ledger ending in `run done` has nothing to resume: give the `report.md` path and stop.

Done when `RUN` is set and the user has seen which run resumes.

## 2. Restore the checkout

`source "$RUN/meta.env"`, then `git checkout "$RUN_BRANCH"` in `REPO`.
A dirty working tree stops the resume: show `git status --short` and let the user decide.

Done when `RUN_BRANCH` is checked out with a clean tree.

## 3. Replay the ledger

The last ledger line per subject gives its next action.
Agents from the previous session are gone; every re-dispatch is a fresh agent whose name carries a `b` suffix (`Impl02r2b`), because the old `omp/task/<name>` branches still exist.

| Subject | Last event | Next action |
|---|---|---|
| plan | none | step 3: pick the route, `policy plan`, log `plan route` |
| plan | `route` | `scout` has no line: for `mode=direct`, step 4 from the dispatch with no `SCOUTS`; otherwise step 3, keeping existing `scout/*.md` files and dispatching only the missing areas. A later `route` line (planner escalated) restarts scouts for the new mode |
| scout | `start` | `SKILL.md` step 3; keep existing `scout/*.md` files and dispatch only the missing areas |
| scout | `done` | step 4 from the dispatch, with the last `route` line's `mode` as `MODE` |
| plan | `start` | step 4 from the dispatch |
| plan | `done` or `revised` | step 4: post `plan.md`, log `plan approved`, queue the plan nodes (with `depth` lines); `done nodes=0` goes straight to step 10 |
| plan | `approved` | write any missing `queued` lines, then waves |
| plan node | `queued` | if no `depth` line follows it, run `scripts/policy review "$RUN" <id>` and log `depth`; then step 5 in its wave |
| plan node | `implement round=K agent=A` | if `omp/task/A` has commits beyond its merge-base with `RUN_BRANCH`, step 6 from item 1 with that branch (the gates in item 2 run again); otherwise log `implement round=K agent=<new name>` and re-dispatch round K |
| plan node | `review round=K` | `BASE` and `HEAD` come from the `- Range:` line of `reviews/<id>-rK.md` (`grep -m1`); run `scripts/policy review "$RUN" <id>` for the focus list `FOCUS=F1..Fm` and let `R` be the number of `escalate round=K` lines for the id that sit in `ledger.md` after that id's `review round=K` line (an `escalate round=K` line before it was written during implementation, e.g. by the user, and is already part of the initial dispatch). The round's initial reviewers are the primary plus `F1..F(m-R)` (the policy output is cumulative, so subtract the round's own review-time escalations); the round's single escalation dispatch, when `R >= 1`, is `F(m-R+1)` as file `-f<m-R+1>`, and `F(m-R+2)..Fm` are deferred to the next round. Every reviewer in that set with a saved `reviews/<id>-rK.json` or `reviews/<id>-rK-f<N>.json` is done, so redispatch (step 6 item 7, fresh names with a `b` suffix) only the set members whose verdict file is missing, each on its package (`reviews/<id>-rK.md`, or its copy `reviews/<id>-rK-f<N>.md`, made again from the package when missing). When every initial reviewer's verdict exists, run step 6 item 8 on the saved verdicts: log each `escalate.level` not `none` that has no matching `escalate round=K` line after the `review` line (recompute `R` after each), re-run `policy review`, log `depth`, and dispatch `F(m-R+1)` only when `R` was 0 before this round's first such line; with `R >= 1` already, nothing more is dispatched this round. Then go on to step 6 item 9 with all verdicts; when no package exists, step 6 item 5 |
| plan node | `pass` or `ruled` | `git log --format=%s "$BASE_SHA..$RUN_BRANCH"` has no line starting `<id>: `: run step 7 from item 2; otherwise finish the missing step 7 items 4 and 5 |
| plan node | `fail` or `fence` | step 8, findings key from the ledger line: `fence` text → `FENCE_VIOLATIONS`; `fail` text `cherry-pick conflict: <paths>` → `CONFLICT_PATHS`; `fail` text `empty diff` → none; any other `fail` → `PREV_VERDICT`, the comma-joined paths of the existing `reviews/<id>-rK.json` and `reviews/<id>-rK-f<N>.json` files whose recomputed verdict fails; the re-dispatch reroutes with `scripts/specialists route` |
| plan node | `depth` | nothing new; it is the plan node's level record. Act on the last line that is neither `depth` nor `escalate` (`queued` means step 5, `review round=K` the review row), after the `escalate` row's check |
| plan node | `escalate round=K level=L` | re-run `scripts/policy review "$RUN" <id>` and write the missing `depth` line (steps 4 and 6 item 8); then act on the plan node's last line that is neither `depth` nor `escalate`, never as a fresh `queued`: the new focus joins the next reviewer dispatch, or the pending one of a `review round=K` |
| plan node | `merged` | nothing |
| plan node | `blocked` | ask the user, as in step 9 |
| council | none, `start` or `verify` | step 10: ask `scripts/policy council "$RUN"` again; `skip` logs `council skipped`, `run` dispatches a fresh chair |
| council | `skipped` | step 11 |
| council | `done` | step 10 verdict handling, or step 11 when this was the second council |

When meta.env sets `SPECIALISTS`, every re-dispatch of an implementer or reviewer reroutes the plan node with `scripts/specialists route "$RUN" <id>` and passes `SPECIALIST` (and the implementer's per-item `model`) exactly as steps 5 and 6 do; a chair re-dispatch passes `SPECIALISTS`, and `POLICY` when meta.env sets it.
A run whose meta.env has no `SPECIALISTS` resumes unchanged; a run without `POLICY` uses the lowest floors, as the scripts do.

Done when every subject has its next action written down.

## 4. Rebuild the todo list

`init` the full list from the replay, following the route: `Scout` only when the ledger has a `scout` line (a `plan route mode=direct` with no `scout` lines means `Scout` is dropped), `Plan`, one `Wave W` phase per wave with `<id>: <state>` items, `Council` unless the ledger shows `council skipped` (then dropped), `Finish`.
Then mark finished phases and merged items `done` and blocked items `block`.

Done when the todo list matches the ledger; continue at the earliest next action from step 3.
