---
name: node-loop
description: exitnode loop - drive a goal through a proportional route (direct, investigate or plan), isolated implementers per plan node, cross-provider review at a per-plan-node level with kickback, and a model council only when a plan node needs it. Use on `exitnode <goal>`, or to resume a node-loop run.
---

# node-loop orchestrator

You are the orchestrator of one run.
Agents do the work and write it to files in the run dir; you hold paths, verdict JSON and ledger state, and you move plan nodes from one transition to the next.
Terms (plan node, fence, creep, shrink, kickback, wave) are defined in `skill://node-spec`; read it before step 4.

## Ground rules

- **Scripts.** `scripts/<name>` means `<skill dir>/scripts/<name>`, where `<skill dir>` is the `[Skill directory: ...]` path appended to this skill. Use the absolute path in every command.
- **Run state.** After step 2, every bash call starts with `RUN=<run dir>; source "$RUN/meta.env"`, giving `REPO`, `BASE_BRANCH`, `RUN_BRANCH`, `BASE_SHA`, `SPECIALISTS` (the run's snapshot of the repo's `.node-loop/specialists/`) only when the repo has one, and `POLICY` (the run's snapshot of `.node-loop/policy.md`) only when the repo has one. Run git commands in `REPO` with `RUN_BRANCH` checked out. Scripts read `POLICY` themselves; pass it to agents only when set.
- **Ledger.** Every transition is one line written by `scripts/ledger "$RUN" <subject> <event> k=v... [-- text]`, before you act on it. Every key shown in the calls below is required; exit 2 prints the missing or invalid key, so fix the line and rerun until it appends. Exit 1 means a gate refused the line (`ledger: refused: <reason>`, nothing appended): it is a code decision, so never retry the same line and never edit `ledger.md` or `$RUN/policy.md` to get past it. Act by reason:
  - `limit concurrency`: dispatch the plan node when a slot frees.
  - `limit rounds`: the plan node is out of rounds; go to step 9.
  - `limit elapsed`: stop dispatching, write `$RUN/report.md` with only a `## Result` section (goal, `RUN_BRANCH`, the plan nodes' states from the ledger, and the refusal reason; `outcome.md` may not exist, so do not run step 11), run `scripts/ledger "$RUN" run incomplete reason=elapsed -- <reason>` (the one run-level line you write by hand), and tell the user to resume later (the clock restarts at `run resume`).
  - `limit councils`: no further council runs; go to step 11. The chair, not you, runs `council start`: when it yields `verdict: fix` with empty `fix_nodes` and its `council/verdict.md` `## Verdict` text carries `limit elapsed` or `limit councils`, step 10 acts on that reason as here.
  - `round order`: your round number is out of sequence (`implement round=<K> is not the next round <N>`, `pass round=<K> is not the current round <R>`). Re-read the plan node's ledger lines (its last `implement`, `review` and `fail` events). An `implement` after a `review` line is round R+1, so no `fail` line is needed before the next round. Only a last `implement` followed by a `run resume` line (an implementer lost with its session, `resume.md`) keeps round R, once per resume; a repeated `implement` in the same session is round R+1 and counts against `## Rounds`. Otherwise use the round the reason names. Never edit the ledger, and do not guess a round twice.
  - a refused `pass` whose reasons are `unmet:` lines: run `scripts/ledger "$RUN" <id> fail round=<K> blockers=<count> majors=0 -- <the unmet reasons>` and go to step 8. A `pass` refused for `round order` is handled by the `round order` bullet, never logged as `fail`.
  - a refused `run done` cannot happen through step 11, which uses `scripts/finish`.
  - `run already started`: a `run start` line already exists (`run-init` writes it once); never log a second one. Resume the run instead (`resume.md`).
  - exit 2 with a message about `.ledger.lock` (this exit 2 is not an invalid line, so do not rerun it): another writer holds the ledger lock (or a killed process left it); stop and tell the user, who removes `$RUN/.ledger.lock` once nothing else is writing.
- **Paths only.** An agent's `context` and `task` carry `KEY=value` lines of absolute paths and short values, plus at most one instruction sentence. Agents read the files themselves; scout output, file contents and this conversation stay out of their prompts.
- **Fresh agents.** Every dispatch is a new agent with a new name. Kickbacks go to a fresh implementer; finished agents are never messaged or revived.
- **Main checkout.** Scouts and the planner run in REPO without isolation, so they never run the target project's code or tests; only implementers run them, in their own checkouts.

## Progress

- **Todo mirror.** The omp `todo` list mirrors the ledger with phases `Scout`, `Plan`, `Wave 1` ... `Wave N`, `Council`, `Finish`. Each wave phase holds one item per plan node reading `<id>: <state>`, for example `02-auth: review round 2`. When a plan node's state changes, `rm` its old item and `append` the new text to its wave phase; mark `merged` items `done` and `blocked` items `block`. Close a phase with `done` when its ledger work is complete. A phase the run skips (`Scout` for route `direct`, `Council` after `council skipped`) is dropped with `rm`, or marked `done` with the text `skipped`, as soon as the ledger records the decision.
- **Status.** While a wave runs, post a three-line status whenever a result arrives or a `wait` returns and five minutes or more have passed since the last one; the first line shows the session's elapsed minutes against the `ELAPSED` limit of `scripts/policy limits "$RUN"`:

```
Wave 2 of 3: 1 merged, 2 running, 0 blocked, 14 min in, elapsed 14 of 240 min
02-auth: review round 2 | 03-ui: implement round 1
Next: 02-auth verdict
```

## Steps

### 1. Preflight

Run `scripts/preflight` in the target repo.
On failure, show its output verbatim and stop; the user fixes it with `exitnode setup`.

Done when preflight printed `ok`.

### 2. Start or resume

- **New run:** run `scripts/run-init "<goal>"` in the target repo with the user's goal verbatim; its last output line is the run dir. If it refuses (dirty tree, detached HEAD), show the reason and stop. Build the todo list with `init`: `Scout`, `Plan`, `Council`, `Finish`; phases a route or review level skips are closed as skipped when the decision is made (see Progress).
- **Resume** (the user says resume, or names a run dir): follow [`resume.md`](resume.md).

Done when `$RUN/meta.env` is sourced, `RUN_BRANCH` is checked out, and the todo list matches the ledger.

### 3. Route and scout

Pick the route from the goal's uncertainty and dependencies:

- `direct`: an already-scoped ticket (names the change and how to check it, one coherent change, no open question).
- `investigate`: high uncertainty (unknown cause or approach, or the goal asks a question).
- `plan`: understood work with several dependent parts or modules.

Run `scripts/policy plan "$RUN" <route>`; it prints `MODE=<max(route, floor)>` and `MIN=<floor>`. Exit 2: show its output and stop. Run `scripts/ledger "$RUN" plan route mode=<MODE> min=<MIN> -- <reason>`, then act on `MODE`:

- `direct`: no scouts. Run no `scout` ledger line and close the `Scout` phase as skipped.
- `investigate`: dispatch question-answering scouts. Pick two to four areas as below, and give each the task "Answer these open questions for GOAL from <area>: <questions from goal.md>; cite files and commands." instead of mapping.
- `plan`: dispatch mapping scouts, one per area, with the task "Map <area> for GOAL: relevant files, entry points, conventions, test commands, risks."

Pick two to four areas of the repo the goal touches (`git ls-files` and the top-level layout are enough to choose).
In a run with `SPECIALISTS`, take the areas from the specialists whose `## Owns` the goal touches: read each `$SPECIALISTS/*.md` Owns list and use one area per touched specialist, merging the smallest when more than four.
Run `scripts/ledger "$RUN" scout start n=<count>`.
Dispatch one bundled `scout` agent per area in ONE `task` call, not isolated, with `context` `GOAL=$RUN/goal.md` and `REPO=$REPO`, and the per-item `task` for the mode.
Scouts are read-only, so land each report without reading it: `cp "agent://<scout id>" "$RUN/scout/<area-slug>.md"` (bash resolves `agent://` paths).
Run `scripts/ledger "$RUN" scout done` and close the `Scout` phase.

Done when `plan route` is in the ledger and, for `investigate` and `plan`, one `scout/*.md` file exists per scout and the ledger shows `scout done`; for `direct`, no scouts ran.

### 4. Plan

Run `scripts/ledger "$RUN" plan start`.
Dispatch `node-planner`, not isolated, with context `RUN_DIR`, `GOAL` (`$RUN/goal.md`), `MODE` (the route from step 3), `SCOUTS` (`$RUN/scout`; omitted for `MODE=direct`), `SPECIALISTS` (`$RUN/specialists`) when meta.env sets it, and `POLICY` (`$POLICY`) when meta.env sets it.

- **`needs-input`:** ask the user the `questions` verbatim, append their answers word for word to `goal.md` under `## Answers`, and dispatch a fresh planner with the same context.
- **`escalate`** (only possible with `MODE=direct`): the planner found open questions that need investigation. Re-run step 3 with route `investigate`: clamp with `scripts/policy plan`, log a new `plan route mode=investigate min=<MIN> -- planner escalated: <first question>`, dispatch the question-answering scouts with the planner's `questions` (append them to `goal.md` under `## Open questions`), then dispatch a fresh planner with `MODE=investigate` and the same context.
- **`planned`:** if `nodes/` holds zero plan nodes (valid only for `MODE=investigate`, when the findings show no code change is needed), run `scripts/ledger "$RUN" plan done nodes=0 waves=0`, then `plan approved`, close the `Plan` phase, and go straight to step 10, which skips the council; there is no wave. Otherwise resolve every plan node in `nodes/`: run `scripts/policy review "$RUN" <id>`, and in a run with `SPECIALISTS` also `scripts/specialists route "$RUN" <id>`. On any exit 1, dispatch a fresh planner with the same context plus `PLAN_FEEDBACK=<the error output verbatim>` in its task and handle its result as above. Then run `scripts/ledger "$RUN" plan done nodes=<count> waves=<count>`.

Post the `plan.md` path and its plan node table to the user as information, then continue straight to step 5 without waiting for a reply.
The user steers by interrupting; a run never pauses for plan approval.
On a change request, run `scripts/ledger "$RUN" plan revised -- <one-line summary>`, dispatch a fresh planner with the same context plus `PLAN_FEEDBACK=<the user's words verbatim>` in its task, and handle its result as above; plan nodes already merged stay merged, and the rest are queued again from the revised plan.
Once the plan is posted, run `scripts/ledger "$RUN" plan approved` (it marks the plan final for the ledger and forge, no user action involved), then for every plan node `scripts/ledger "$RUN" <id> queued wave=<W> deps=<a,b or ->` followed by `scripts/ledger "$RUN" <id> depth level=<LEVEL> min=<MIN> reviewers=<REVIEWERS>` from its `policy review` output, and append one `Wave W` phase per wave with items `<id>: queued`.

Done when the ledger shows `plan approved` and one `queued` line per plan node file in `nodes/`.

### 5. Dispatch a wave

Run `scripts/pre-dispatch "$RUN" <W>` first (exit 2: show its output and stop). It leaves the main checkout clean and logs any dirt as written by the scouts, planner or orchestrator, never by an implementer.
The wave's ready plan nodes are those whose dependencies are all merged.
For each, run `scripts/ledger "$RUN" <id> implement round=1 agent=Impl<NN>r1` until one is refused with `limit concurrency` (act as in Ledger: the rest wait). Dispatch the logged ones in ONE `task` call, `agent: node-implementer`, `isolated: true`, `name: Impl<NN>r<K>`. Dispatch each remaining ready plan node, logging its `implement` line first, as soon as another plan node leaves `implement` and `review` (merged, blocked, or failed) and a slot frees. Each item has:

- shared `context`: `RUN_DIR`, `BRIEF` (`$RUN/brief.md`), `CONTRACTS` (`$RUN/contracts.md`), `PARKING` (`$RUN/parking.md`);
- per-item `task`: `NODE`, `REPORT` (`$RUN/reports/<id>.md`), `ROUND`, `DEP_SECTIONS` (the plan node's `Depends on` ids, or `none`), and the sentence "Implement the plan node in NODE inside its fence."
- **Specialists.** In a run with `SPECIALISTS`, run `scripts/specialists route "$RUN" <id>` per plan node. When it prints `SPECIALIST=<path>`, add that line to the item's `task`; when it also prints `MODEL=<model>`, set the item's `model` field to that value. When it prints nothing, the item is exactly as above. Kickbacks (step 8) route again the same way.

Done when every ready plan node of the wave has an `implement` ledger line and a running implementer.

### 6. Check each implementer result

Handle each result as it arrives; other plan nodes keep running.

1. **Find the work.** Read-only. `BRANCH` and `BASE` are the result's `branchName` (`omp/task/<agent id>`) and `branchBaseSha`. When the result lacks them, use `git branch --list 'omp/task/*'` to find the agent's branch and `BASE=$(git merge-base "$RUN_BRANCH" "$BRANCH")`. When no branch exists, set `BASE` and `HEAD` both to `$(git rev-parse "$RUN_BRANCH")`, so the gates see an empty diff. Otherwise set `HEAD=$(git rev-parse "$BRANCH")`.
2. **Gates.** Run `scripts/check-result "$RUN" <id> <K> "$BASE" "$HEAD"` before anything else, blocked results included. It runs the leak check (REPO holds no implementer writes) and then the fence check on `BASE..HEAD`.
   Exit 0: go to item 3.
   Exit 2: show its message and stop, since REPO may need a human.
   Exit 1: it stashed any leak out of REPO, wrote the `fence` ledger line, captured the `.patch`, and printed the violating paths. Kick back (step 8) with `FENCE_VIOLATIONS` set to those paths. No reviewer sees a violation.
   The check runs per result, so a leak belongs to the plan node whose result triggered it.
3. `status: blocked`: run `scripts/ledger "$RUN" <id> blocked round=<K> -- <first concern>`, show the user the concerns, and continue with plan nodes that do not depend on this one.
4. Shrink: a branch with no commits beyond `BASE` is shrink: run `scripts/ledger "$RUN" <id> fail round=<K> blockers=1 majors=0 -- empty diff` and kick back (step 8) without `PREV_PATCH`; the next implementer reads `REPORT`.
5. Run `PACKAGE=$(scripts/review-package "$RUN" <id> <K> "$BASE" "$HEAD")` and `scripts/ledger "$RUN" <id> review round=<K>`.
6. Resolve the review: run `scripts/policy review "$RUN" <id>`; exit 1: show its message and stop, since a human must fix the plan node. It prints `LEVEL=`, `MIN=`, `REVIEWERS=` and one `FOCUS=<text>` line per focus. Before any reviewer runs, copy the package once: `cp "$PACKAGE" "$RUN/reviews/<id>-r<K>-base.md"`. Every focus copy of this round (initial, escalation, deferred) is made from that base file, never from `$PACKAGE`, which collects the other reviewers' `## Review` sections: `cp "$RUN/reviews/<id>-r<K>-base.md" "$RUN/reviews/<id>-r<K>-f<N>.md"` for N = 1..focuses, N being the position of the `FOCUS=` line (the primary reviewer keeps `$PACKAGE`).
7. Dispatch in ONE `task` call, not isolated: the primary `node-reviewer`, `name: Rev<NN>r<K>`, with `RUN_DIR`, `BRIEF`, `NODE`, `REPORT`, `ROUND`, `PACKAGE`, `BASE`, `HEAD`, `LEVEL=<LEVEL>` (the effective level from `policy review`), and `SPECIALIST=<path>` when `scripts/specialists route "$RUN" <id>` printed it; plus one focus reviewer per `FOCUS=` line, `name: Rev<NN>r<K>f<N>`, with the same keys except `PACKAGE=$RUN/reviews/<id>-r<K>-f<N>.md`, plus `FOCUS=<text>`. Save the primary JSON verbatim to `$RUN/reviews/<id>-r<K>.json` and each focus JSON to `$RUN/reviews/<id>-r<K>-f<N>.json`. At `LEVEL=standard` there is only the primary reviewer.
8. Escalation. When any reviewer's `escalate.level` is not `none`, run `scripts/ledger "$RUN" <id> escalate round=<K> level=<level> -- <focus>` (the focus is never empty; the ledger rejects it; every escalation is logged, the escalation cap of item 9 limits only automatic dispatch), re-run `scripts/policy review "$RUN" <id>` and log `scripts/ledger "$RUN" <id> depth level=<LEVEL> min=<MIN> reviewers=<REVIEWERS>`. The new focus is reviewed before the round lands: the gate in item 9 dispatches it. When the user interrupts to escalate named plan nodes, write the same `escalate` line for each (`round` = its current round, 0 while queued) with the user's stated risk as its focus text, re-run `policy review` and log `depth`; a user escalation is never refused by the escalation cap. Where the new focus is reviewed depends on the plan node's last ledger event: during implementation it is dispatched with that round's initial reviewers (its `escalate` line precedes the `review` line); for a plan node already in review the item 9 gate dispatches it; for a queued plan node it joins the next round; for a passed plan node not yet landed (last event `pass` and no commit of that `pass` round on `RUN_BRANCH` yet: the lines of `git log --format=%s "$BASE_SHA..$RUN_BRANCH"` starting `<id>: ` number no more than the plan node's `merged` lines, which also holds for a rework round after an earlier landed commit) the item 9 gate runs for the round of that `pass` before step 7 item 2 lands it; for a merged plan node (last event `merged`) the run does not reach step 10 until the new focus is reviewed: dispatch one focus reviewer in ONE `task` call with the keys of item 7 for the round of its last `review` line, `BASE=$(git rev-parse <merged sha>^)` and `HEAD=<merged sha>` (the landed commit on `RUN_BRANCH`, from the `merged` line), `LEVEL=<LEVEL>`, `FOCUS=<text>`, and `PACKAGE` a copy of `$RUN/reviews/<id>-r<K>-base.md` as `$RUN/reviews/<id>-r<K>-f<N>.md`; save its JSON as `$RUN/reviews/<id>-r<K>-f<N>.json`. When that verdict fails (blocker, major, `scope.creep` or `scope.shrink`), run `scripts/ledger "$RUN" <id> fail round=<K> blockers=<count> majors=<count> -- <top claim>` and kick back (step 8, landed-review bullet) without `PREV_PATCH`, since the landed work is already on `RUN_BRANCH`: the implementer starts from the current `RUN_BRANCH` HEAD and reads `REPORT`; the rework lands again through steps 6 and 7 as a further commit. A `council` level also makes step 10 run the council (`scripts/policy council` sees it through the ledger).
9. Gate and verdict. A round goes to step 7 only when every `FOCUS=` line of the last `scripts/policy review "$RUN" <id>` output has a verdict file `$RUN/reviews/<id>-r<K>-f<N>.json` for round K. For each missing one, dispatch its focus reviewer in ONE `task` call (same keys and save rules as item 7, `LEVEL=<LEVEL>` from the last `policy review`, package copied from `$RUN/reviews/<id>-r<K>-base.md`), then apply item 8 to their outputs and repeat the gate. The loop is bounded by the escalation cap, a fixed number derived from the ledger: the gate dispatches focuses automatically only while the `<id> escalate round=<K>` lines after the round's `review round=<K>` line number at most 2 (count them in `ledger.md`; `policy review` and its de-duplication on exact text do not bound anything, since a reworded risk is a new focus). Past the cap (3 or more such lines) dispatch nothing automatically: the escalations are still logged as usual, but stop that plan node and ask the user whether to dispatch the remaining focuses (every `FOCUS=` still without a verdict); an answer to dispatch them is a user escalation (item 8), which the cap never refuses. Without that answer the plan node is `blocked` (`scripts/ledger "$RUN" <id> blocked round=<K> -- escalation cap`): it never lands with a focus that has no verdict, and nobody rules it past that. The round's verdict is `fail` when, for any reviewer, any blocker or major exists or `scope.creep` or `scope.shrink` is non-empty, whatever the reviewer wrote. Sum blockers and majors across the failing reviewers. Pass goes to step 7. Fail: run `scripts/ledger "$RUN" <id> fail round=<K> blockers=<count> majors=<count> -- <top claim>` and go to step 8.

Done when the plan node has a saved verdict and a `pass` or `fail` path chosen, or a `fence` (check-result) or `blocked` ledger line.

### 7. Pass: land the work

1. Run `scripts/ledger "$RUN" <id> pass round=<K>`. The ledger refuses it (`ledger: refused: unmet: ...`) unless every verdict file of the round exists and recomputes to pass; on refusal log `fail` from the `unmet:` reasons and go to step 8, never land the work.
2. On `RUN_BRANCH`, run `git cherry-pick --no-commit "$BASE..$HEAD"`, then `git commit -m "<id>: <goal line from the plan node heading>"`. One commit per plan node keeps the run branch readable; the task branch's generic commit messages never reach it.
3. On conflict: run `git cherry-pick --abort`. If that fails, stop and ask the user; never run `git reset --hard`, because the user may have uncommitted edits in this checkout. Otherwise run `scripts/ledger "$RUN" <id> fail round=<K> blockers=1 majors=0 -- cherry-pick conflict: <paths>` and kick back (step 8) with `CONFLICT_PATHS`. The next implementer starts on the new `RUN_BRANCH` HEAD.
4. Append to `contracts.md` a `## <id>` section holding the plan node's `Exposes:` line.
5. Run `scripts/ledger "$RUN" <id> merged commits=<short sha>..<short sha>` with the new commit's short sha on both sides.

Done when the commits are on `RUN_BRANCH`, `contracts.md` has the `## <id>` section, and the ledger shows `merged`.
When every plan node of the wave is merged or blocked, close the wave phase and dispatch the next wave (step 5).

### 8. Fail: kick back

After a `fail` or `fence` at round K:

- K < `ROUNDS` (`ROUNDS` from `scripts/policy limits "$RUN"`): run `scripts/ledger "$RUN" <id> implement round=<K+1> agent=Impl<NN>r<K+1>` (a `limit` refusal is handled as in Ledger) and dispatch a fresh `node-implementer` exactly as in step 5, one item, with `ROUND=<K+1>`, `PREV_PATCH=$RUN/reviews/<id>-r<K>.patch` and the findings key of the kickback, then continue at step 6:
  - review `fail`: `PREV_VERDICT=<comma-joined paths of every failing verdict>`, that is `$RUN/reviews/<id>-r<K>.json` and each `$RUN/reviews/<id>-r<K>-f<N>.json` whose recomputed verdict failed;
  - `fence` (check-result, leak or fence): `FENCE_VIOLATIONS=<comma-joined paths>`;
  - cherry-pick conflict: `CONFLICT_PATHS=<comma-joined paths>`;
  - empty diff: no findings key and no `PREV_PATCH`; an empty branch after a leak uses `FENCE_VIOLATIONS` instead, with the leaked paths.
  - landed-review `fail` (the plan node's last event before this `fail` was `merged`, item 8): `PREV_VERDICT` as for a review `fail` and no `PREV_PATCH`, since the landed work is already on `RUN_BRANCH`; the implementer starts from the current `RUN_BRANCH` HEAD and reads `REPORT`.
- K = `ROUNDS`: the rounds are spent and no further implementer starts; go to step 9.

Done when the plan node has a new `implement` line or has reached step 9.

### 9. Out of rounds

A plan node that failed round K = `ROUNDS` has spent its rounds. Run `scripts/ledger "$RUN" <id> blocked round=<K> -- rounds exhausted`, show the user its open blockers, majors, creep and shrink items, and do not dispatch its dependants, direct or transitive: they stay `queued` and count as blocked for step 10. Nothing of it lands: no agent or orchestrator judgment lands failed work. A human may raise `## Rounds` in `$RUN/policy.md` and resume (`resume.md`).

Done when the plan node has a `blocked` line and the user has seen its open findings.

### 10. Council

Runs when every plan node is merged, blocked, or `queued` behind a blocked plan node (it can never be dispatched), or step 4 found zero plan nodes. Ask `scripts/policy council "$RUN"`. Exit 1 (a plan node fails `scripts/policy review`): show its message and stop, since the run needs a human.

- `skip` (no plan node resolves to `council`, or there are no plan nodes): run `scripts/ledger "$RUN" council skipped -- <reason>` (for example "no plan node resolved to council" or "no code change needed"), close the `Council` phase as skipped, and go to step 11.
- `run`: dispatch `council-chair`, not isolated, with `RUN_DIR`, `GOAL`, `BRIEF`, `REPO`, `BASE_SHA`, `RUN_BRANCH`, `NEXT_NN` (one above the highest existing plan node number), `LEDGER` (absolute path to `scripts/ledger`), `SPECIALISTS` (`$RUN/specialists`) when meta.env sets it, and `POLICY` (`$POLICY`) when meta.env sets it.

The chair writes the `council` and `seat-N` ledger lines itself.

- `verdict: clean`: go to step 11.
- `verdict: fix`: first read `council/verdict.md`: when `fix_nodes` is empty and its `## Verdict` text carries `limit elapsed`, the chair's `council start` was refused for time, so do not dispatch another chair: write `$RUN/report.md` with only a `## Result` section as in the `limit elapsed` rule of the ground rules, run `scripts/ledger "$RUN" run incomplete reason=elapsed -- <reason>` and tell the user to resume later; when it carries `limit councils`, go to step 11. Otherwise queue each fix plan node with `scripts/ledger "$RUN" <id> queued wave=<next W> deps=<a,b or ->`, resolve it with `scripts/policy review "$RUN" <id>` and log `depth` as in step 4 (exit 1: stop and ask the user, since no planner is left to correct it), append its `Wave W` phase, and run it through steps 5 to 9. When those merge, run the council again while the ledger allows it. Once `## Councils` council runs are done (default 2) no further council runs (the ledger refuses `council start` with `limit councils`): go to step 11, which ends the run incomplete because the council is not clean; list the remaining verified findings in `report.md`.
  Before queueing, in a run with `SPECIALISTS`, run `scripts/specialists route "$RUN" <id>` for every fix plan node and dispatch it with the `SPECIALIST` and `model` additions of step 5. Exit 1: stop and ask the user, since no planner is left to correct the fix plan node.

Done when the ledger shows a `council done` line after the last merge (at most `## Councils` council runs), or a `council skipped` line.

### 11. Finish

Run `scripts/finish "$RUN"` first. It runs every required check at the `RUN_BRANCH` HEAD, writes `outcome.md` and logs `run checks` and then `run done` or `run incomplete reason=requirements`; exit 2: show its output and stop. Never write `run done` by hand, never write `run incomplete reason=requirements` by hand, and never skip `finish` because the checks passed earlier.

Then write `$RUN/report.md` with these sections, appending file-backed ones with `cat "$RUN/<file>" >> "$RUN/report.md"` so their content stays out of your context:

1. `## Result`: goal, route (the last `plan route` mode), `RUN_BRANCH`, `BASE_SHA..RUN_BRANCH`, final council verdict or `skipped`, and the outcome (`done` or `incomplete`, from the last ledger line).
2. `## Decisions`: the ledger's `plan route`, `depth`, `escalate` and `council skipped|done` lines, copied with `grep -E ' (plan route|depth|escalate|council skipped|council done)( |$)' "$RUN/ledger.md"` or an equivalent that keeps ledger order.
3. `## Plan nodes`: one row per plan node with its specialist (or `none`; in runs without `SPECIALISTS` the column is omitted), its final review level, rounds used, outcome (merged, blocked, or queued behind a blocked plan node) and commit range.
4. `## Outcome`: `cat "$RUN/outcome.md"`.
5. `## Nits`: every nit from the saved `reviews/*.json` verdicts (focus verdicts included) and the last chair JSON's `verified` entries.
6. `## Parking`: `parking.md`.
7. `## Cleanup`: the `git branch -D` command for the merged `omp/task/*` branches.

Close the `Finish` phase and give the user the `report.md` path and `RUN_BRANCH`; when the outcome is `incomplete`, also give the unmet items from `outcome.md` and say that the run can be resumed once they are addressed.

Done when `report.md` has all seven sections and the ledger's last line is `run done` or `run incomplete`.
