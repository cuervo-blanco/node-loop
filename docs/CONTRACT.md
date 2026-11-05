# node-loop build contract

Single source of truth for names, file layout, schemas and the ledger grammar.
Every skill, agent, script and the extension follows this file; change it here first.

## Glossary

- **node**: one unit of planned work. The smallest change one fresh agent can implement and one reviewer can pass or fail from the diff alone. Always written "plan node" or `nodes/NN-slug.md` in prose, never bare "node", so agents never read it as Node.js.
- **fence**: a node's owned paths plus its out-of-scope list. Leading word in every prompt.
- **creep**: a change the node did not ask for. **shrink**: a stub, TODO, weakened or skipped test, or unmet acceptance item.
- **kickback**: a failed review, fence check or leak check; the orchestrator dispatches a new, fresh implementer.
- **wave**: the set of plan nodes whose dependencies have all passed; they run in parallel.
- **run dir**: per-run state folder, outside the repo.
- **orchestrator**: the main omp session running the `node-loop` skill.

## Repository layout

```
package.json                     name "node-loop"; omp.extensions -> ["extensions/node-loop/index.ts"]
.omp-plugin/marketplace.json     catalog for /marketplace add exit-node/node-loop
skills/node-loop/SKILL.md        orchestrator procedure
skills/node-loop/resume.md       resume procedure, read when the user says resume
skills/node-loop/scripts/        preflight, run-init, ledger, require, complete, finish, check-result (fence-check + leak-check), pre-dispatch, review-package, specialists, policy (bash + git only); sections.sh (sourced helper: section, first_line, items); checks.sh (sourced helper: the required-command collection shared by finish and complete)
skills/node-spec/SKILL.md        what a plan node is, sizing rules, smells
skills/node-spec/template.md     plan node file template
skills/node-council/SKILL.md     chair procedure: dispatch seats, verify findings
agents/node-planner.md
agents/node-implementer.md
agents/node-reviewer.md
agents/council-chair.md
agents/council-seat-1.md  council-seat-2.md  council-seat-3.md
extensions/node-loop/index.ts    keyword hook, /exitnode command, setup, wiring
extensions/node-loop/setup.ts    role pickers, isolation settings
extensions/node-loop/forge/      ledger parser, localhost server, page
docs/CONTRACT.md                 this file
.node-loop/specialists/<name>.md  optional, in the target repo (not this one): specialist config, see "Project configuration"
.node-loop/policy.md             optional, in the target repo (not this one): configured minimums, see "Policy file"
tests/                           run, lib.sh, one <script>.test.sh per script; see "Tests"
README.md
```

## Model roles

Agents reference roles only. `exitnode setup` writes them; the user keeps them current.

| Role | Agent(s) | Default (author's machine) |
|---|---|---|
| `node-plan` | node-planner | anthropic/claude-opus-5-5 |
| `node-implement` | node-implementer | anthropic/claude-sonnet-5-5 |
| `node-review` | node-reviewer | openai-codex/gpt-6.1-sol |
| `node-chair` | council-chair | anthropic/claude-opus-5-5 |
| `council-seat-1` | council-seat-1 | anthropic/claude-opus-5-5 |
| `council-seat-2` | council-seat-2 | openai-codex/gpt-6.1-sol |
| `council-seat-3` | council-seat-3 | muse-code/muse-wonder-full-1.0 |

Author defaults are this project's own picks; setup offers one only when omp resolves it for you.

Required omp settings: `task.isolation.enabled: true`, `task.isolation.merge: branch`, `task.isolation.apply: false`.
`apply: false` keeps each implementer's work on its `omp/task/<id>` branch; the orchestrator lands it only after review passes.

Preflight (`scripts/preflight`) fails if any role above is missing from `omp config get modelRoles`, if a role's value (without a thinking suffix) is not a `selector` in `omp models --json`, or if any isolation setting differs, and prints the problem plus `Run: exitnode setup`.
Preflight also fails if the current repo has no `user.name` or no `user.email` (`git config --get`), and prints the fix `git config user.name` / `git config user.email`.
Reason: omp silently falls back to the parent session's model when an agent's role is missing, an unresolvable id fails mid-run, and a repo with no identity makes every implementer commit fail mid-run.

When project configuration is present, preflight also runs `specialists check` and `specialists models` and adds the problem lines listed in "Project configuration"; the existing checks are unchanged. When `.node-loop/policy.md` is present, preflight also runs `policy check` (see "Policy file").

## Project configuration

Repository-specific configuration lives in the target repo, never in this plugin. A specialist is one module of the repo: who owns which paths, which docs apply, which commands verify it, and optionally which model implements it.

- **Location.** `.node-loop/specialists/<name>.md` at the repo root, committed (an untracked file makes `run-init` refuse a dirty tree, as today). `<name>` is the file stem, matches `^[a-z0-9][a-z0-9-]*$` and is not `none` (a plan node's `## Specialist` of `none` means no specialist, so a file named `none` could never be routed).
- **Present or absent.** Configuration is present when `.node-loop/specialists/` holds at least one `*.md`. With no `*.md` there, everything behaves exactly as before: every script output, meta.env key, ledger line, plan node file and agent context is unchanged.

### Specialist file format

First line `# <name>: <one-line summary>`. Then only these `## ` headings, each at most once:

- `## Responsibilities` (required): non-blank prose; what the module does and its invariants.
- `## Owns` (required): at least one `- ` item in fence syntax (exact path, `dir/`, or a bash pattern whose `*` also matches `/`). The ownership boundary.
- `## Docs` (optional): `- ` items, repo-relative paths that must exist.
- `## Verify` (optional): `- ` items, each one backticked repo-relative command run from the repo root.
- `## Model` (optional): one line `provider/model-id[:level]` (contains `/`, no whitespace), the model for this specialist's implementers.

Headings are written exactly `## <Heading>`: one space after `##`, trailing whitespace allowed. `specialists check` reports any other spacing, because `fence-check <file> <base> <head> Owns` matches the heading line literally and the ownership gate would otherwise fail on a file that passed validation.

Sections are parsed as in `fence-check`: a section is the lines after `## <Heading>` up to the next `## `; an entry is the first whitespace token of a `- ` line with backticks stripped.

### `specialists` script

- `specialists check <specialists-dir> <repo-root>`: validates every `*.md`. Prints one `<file name>: <problem>` line per problem. Exit 0 and silent when valid, 1 on problems, 2 on usage (directory missing, wrong arguments).
- `specialists models <specialists-dir>`: prints `<name> <model>` for each specialist that has a `## Model`, sorted by name. Exit 0; 2 on usage.
- `specialists route <run-dir> <node-id>`: reads the plan node's `## Specialist` section (first non-blank line outside HTML comments, one-line or multi-line; backticks stripped). Missing section or `none`: prints nothing, exit 0. A name: prints `SPECIALIST=<abs path of $SPECIALISTS/<name>.md>` and, when that file has a `## Model`, `MODEL=<model>`; exit 0. Unknown name, or a name in a run whose meta.env has no `SPECIALISTS`: message on stderr, exit 1. Usage, bad node id or missing node file: exit 2.

### Preflight problems

Only when configuration is present, preflight adds these problems (exact prefixes):

- `specialist config invalid: <file>: <problem>`, one per `specialists check` line.
- `specialist model unresolved: <name> = <model>`: the selector (thinking suffix stripped) is not in `omp models --json`.
- `specialist model not granted: <name> = <model>`: no `modelRoles` value has the same selector.
- `specialist model not allowed: <name> = <model>`: `task.perCallModelAllow` is non-empty and lacks the selector.
- `task.perCallModel is '<value>', expected 'on'`: only when some specialist has a model.
- `task.agentModelOverrides sets node-implementer`: only when some specialist has a model.

When any of these occurred it prints `Fix: edit .node-loop/specialists/ or the omp settings named above (README "Project configuration")`. `Run: exitnode setup` still prints only for the existing role and isolation problems.

### Per-call model gating

Facts from omp (`task-agent-discovery.md`, "Per-call model"): a per-call `model` needs `task.perCallModel: on` (default `off`; only the global operator config can raise it); it must be one exact `provider/id[:level]`; it must equal a configured `modelRoles` value to be granted; it must appear in `task.perCallModelAllow` when that list is non-empty; and it conflicts with a `task.agentModelOverrides` entry for the agent. `omp config get` prints `off`, `{}` and `[]` for these defaults.

### Policy file

Optional `.node-loop/policy.md` at the repo root of the target repo, committed. It sets the configured minimums (floors) for the planning route and the review level described in "Planning and review depth". It is independent of specialists: either, both or neither may be present.

- **Format.** Lines before the first `## ` heading are free text. Only six headings are allowed, each optional and at most once, written exactly `## <Heading>` (one space after `##`, trailing whitespace allowed):
  - `## Planning`: one non-blank line (outside HTML comments), `direct|investigate|plan`. The route floor.
  - `## Review`: one non-blank line (outside HTML comments), `standard|specialist|council`. The review level floor.
  - `## Rounds`: one positive integer line. Implementer rounds per plan node.
  - `## Concurrency`: one positive integer line. Plan nodes in flight at once.
  - `## Elapsed`: one positive integer line. Minutes per session.
  - `## Councils`: one positive integer line. Council runs per run.
- **Defaults.** A missing file or a missing section means the floor is `direct` (planning) and `standard` (review): the lowest, so nothing is forced; the limits default to `## Rounds` 4, `## Concurrency` 4, `## Elapsed` 240 minutes and `## Councils` 2. See "Limits and completion".
- **Snapshot.** `run-init` copies the file to `<run-dir>/policy.md` and appends `POLICY=<run-dir>/policy.md` (printf %q) to meta.env, only when the file is present; the snapshot is fixed for the run, except that a human may raise a limit in `<run-dir>/policy.md` before resuming (the orchestrator never edits it). `policy` reads `POLICY` from meta.env and, when the key is absent, `<run-dir>/policy.md` if that file exists. Absent both: no `POLICY=` key, no `policy.md` and unchanged preflight output; routes, review levels and limits still apply with their defaults.
- **Validation.** `policy check <policy-file>` prints one problem per line (unknown heading, duplicate heading, bad spacing in a heading, empty section, more than one value line, value outside the allowed set). Preflight, only when the file is present, prints each problem as `policy config invalid: <problem>` and then `Fix: edit .node-loop/policy.md (README "Project configuration")`. Absent: preflight output is unchanged.

## Planning and review depth

Planning and review are proportional to the work, can be raised by configured minimums, can escalate while a run is going, and every decision is recorded in the ledger. Orders below are total orders; `max` means the higher one.

### Routes (planning)

Order: direct < investigate < plan. The orchestrator picks a route at the start of step 3 from the goal's uncertainty and dependencies, clamps it with `scripts/policy plan <run-dir> <route>` (`MODE=max(route, floor)`, `MIN=floor`), and logs `plan route mode=<route> min=<floor> -- <reason>`.

- `direct`: an already-scoped ticket (names the change and how to check it, one coherent change, no open question). No scouts. The planner gets `MODE=direct` and no `SCOUTS`, and writes `brief.md`, `plan.md` and one plan node (more only when the node-spec sizing rules force a split). When an open question needs investigation the planner yields `status: escalate` with the open questions in `questions` and `nodes: []`; the orchestrator re-routes to `investigate` (a new `plan route` line) and passes the questions to the scouts.
- `investigate`: high uncertainty (unknown cause or approach, or the goal asks a question). Scouts answer the open questions. The planner gets `MODE=investigate`, writes a `## Findings` section in `plan.md` and 0..n plan nodes; 0 only when the findings show no code change is needed, and then the run goes straight to finish with `council skipped`.
- `plan`: understood work with several dependent parts or modules. Scouts map areas as before; the planner gets `MODE=plan` and decomposes into waves (at least one plan node). This is the behaviour before routes existed.

### Review levels (per plan node)

Order: standard < specialist < council. Levels are cumulative.

- `standard`: the required checks (below) plus one independent `node-reviewer`. The minimum for every plan node, i.e. every code change.
- `specialist`: `standard` plus one additional `node-reviewer` per focus, each with `FOCUS=<text>`; at least one focus.
- `council`: `specialist` plus the whole-branch council after all plan nodes merge.

Required checks, at every level: the `check-result` gates (leak check, fence check, ownership check), every `## Acceptance` command, the brief's `## Checks` commands, and the specialist's `## Verify` commands when the plan node has a specialist. The same commands run once more at the final `RUN_BRANCH` revision through `finish` (see "Limits and completion").

The plan node's `## Review` section (see "Plan node file"; optional, missing means `standard`): the first non-blank line outside HTML comments is the declared level; each `- <focus>` item is one focus. Focus items under an effective `standard` level, or no focus under an effective `specialist` or `council` level, are errors.

The planner (and the chair, for fix plan nodes) picks the level by behavioural risk: `standard` when the acceptance commands catch wrong behaviour; `specialist` when the change touches a risk area (security, data, concurrency, public interface, migrations), naming the area as the focus; `council` when a failure would cross plan nodes or ship irreversible or user-visible behaviour.

Effective level (`policy review <run-dir> <node-id>`) = max(declared level, configured floor, highest `escalate` level recorded for the id in `ledger.md`). Focuses are the `## Review` items followed by the `escalate` texts in ledger order; a focus text that repeats an earlier one (exact match after trimming) is a duplicate focus and is dropped, so the first occurrence wins. `REVIEWERS` = 1 + number of distinct focuses.

### Escalation

Escalation only raises; nothing lowers a level or a route below the configured floor.

- Planner, `MODE=direct` only: `status: escalate` raises the route to `investigate`.
- Reviewer: output field `escalate: { level: none|specialist|council, focus }`; the reviewer compares the diff's risk with `LEVEL` and treats as covered every focus in the plan node's `## Review` and in the id's `escalate` lines of `ledger.md`, so a covered risk is not escalated again; `focus` is never empty for a non-`none` level (`ledger` rejects `escalate` without text). A non-`none` level is logged as `<id> escalate round=<K> level=<level> -- <focus>`; its focus becomes one more focus reviewer of the same round. No focus goes unreviewed before landing: a round passes to merge only when every `FOCUS=` line of the last `policy review` has a verdict for the round, so the orchestrator dispatches every focus still missing a verdict (escalation, user or deferred) before computing the round verdict. The escalation cap bounds this: automatic dispatch only while there are at most 2 `<id> escalate round=<K>` lines after the round's `review round=<K>` line, counted from `ledger.md`, so the bound holds on a first run and on resume. Every escalation is logged; the cap limits automatic dispatch: with 3 or more such lines the orchestrator dispatches nothing, stops the plan node and asks the user whether to dispatch the remaining focuses or rule the plan node, and a dispatch answer is a user escalation, which the cap never refuses. `council` also makes the council run.
- User: by interrupting and naming plan nodes; the same ledger line is written for each named plan node (`round` = its current round, 0 while queued). The new focus is reviewed before the run goes on, wherever the plan node stands: with the initial reviewers during implementation, by the gate for a plan node in review, in the next round for a queued one, by the gate before landing for a plan node whose last event is `pass`, and for a merged plan node by a focus reviewer over its landed commit on `RUN_BRANCH` before the run reaches the council step; a failing verdict logs `fail` and sends the plan node to rework, whose result lands as a further commit. No `escalate` line is ever written for a focus that never gets a reviewer.

After every `escalate` the orchestrator re-runs `policy review` and writes a new `depth` line.

### Council decision

The council runs only when some plan node's effective level is `council`: `scripts/policy council <run-dir>` prints `run`; otherwise it prints `skip` and the orchestrator logs `council skipped -- <reason>` and goes to finish. Zero plan nodes always skip.

## Limits and completion

Limits and completion rules are enforced by scripts, not by orchestrator prose: `ledger` calls `scripts/require` after validating a line and before appending it. On a refusal `ledger` appends nothing, prints one `ledger: refused: <reason>` line per reason on stderr and exits 1 (exit 2 stays for an invalid line, and for a ledger lock `.ledger.lock` not taken within 30 seconds).

### Limits

Each limit comes from the run's policy snapshot (`policy limits <run-dir>`; see "Policy file"):

| Heading | What it counts | Default | Refusal reason |
|---|---|---|---|
| `## Rounds` | implementer rounds per plan node; kickbacks = Rounds - 1 | 4 | `limit rounds` |
| `## Concurrency` | plan nodes in flight at once: other plan nodes whose last event (ignoring `depth` and `escalate`) is `implement` or `review` | 4 | `limit concurrency` |
| `## Elapsed` | minutes since the session start: the last `run start`, or the last `run resume` directly after a `run incomplete` | 240 | `limit elapsed` |
| `## Councils` | `council done` lines per run | 2 | `limit councils` |

The `## Councils` limit (default 2) caps the `council done` lines per run (`limit councils`).

Gates, by ledger event:

- `<id> implement round=K`: `limit rounds` when K > Rounds; `round order` when K is not the expected round (the current round R only when the plan node's last event is `implement` and a `run resume` line follows the plan node's last `implement` line, a re-dispatch after a resume; otherwise R + 1, so a second `implement` without a resume, or an `implement` after a `review`, is round R + 1 whether or not a `fail` line was logged); `limit concurrency`; `limit elapsed`.
- `<id> review`, `scout start`, `plan start`: `limit elapsed`.
- `run start`: `run already started` when the ledger already holds a `run start` line (only `run-init` writes it, once).
- `council start`: `limit councils` when `## Councils` (default 2) `council done` lines exist; `limit elapsed`.
- `<id> pass round=K`: `round order` when K is not the plan node's current round; `unmet:` reasons from `complete pass <run-dir> <id> K` (every verdict file of the round exists and recomputes to pass).
- `run done`: `unmet:` reasons from `complete done <run-dir>`.
- Every other event has no gate.

An elapsed refusal ends the session: the orchestrator logs `run incomplete reason=elapsed`; a human may raise `## Elapsed` in `<run-dir>/policy.md` and resume. The session clock starts at the last `run start`, or at the last `run resume` that directly follows a `run incomplete` (among `run` lines); a `run resume` at any other time keeps the running session's clock.

Round order refusals: `round order: implement round=<K> is not the next round <N>` and `round order: pass round=<K> is not the current round <R>`. The orchestrator re-reads the plan node's last `implement`, `review` and `fail` lines and continues with the round the reason names (after a `review` line the next `implement` is round R+1, so repeated failures count against `## Rounds`; no `fail` line is needed first). It never edits the ledger to get past a refusal.

The ledger serialises gate plus append under the lock directory `<run-dir>/.ledger.lock`, so two concurrent writers cannot both pass a gate against the same state; `ledger` exits 2 when the lock is not taken within its bounded wait (about 30 seconds), and a lock left by a killed process is never broken automatically: the run stops for a human.

### Done requirements

`run done` is accepted only when `complete done` finds all of these met (each unmet one is listed as `unmet: <reason>`):

1. A `plan approved` line exists, after the last `plan revised` line when there is one (otherwise `unmet: plan revised but not approved again`).
2. Every plan node file's last event (ignoring `depth` and `escalate`) is `merged`, and every id with a `queued` ledger line after the last `plan revised` line (all `queued` lines when there is none) is a required plan node even when its file is missing.
3. Every commit of `BASE_SHA..RUN_BRANCH` has a subject `<id>: ...` of a known plan node, and each id has as many such commits as `merged` lines.
4. Each landing commit has the same stable patch-id (`git patch-id --verbatim`) as the range its round's review package names, and the last landing of each id recomputes to a passing verdict.
5. The council decision follows the last `merged` line: `policy council` says `run` needs a `council done` line with `verdict=clean blockers=0` and a `council/verdict.md` whose `## Verdict` first line starts `clean` and with a `## Verified` heading and no `## Verified` list item (marker `-`, `*`, `+`, `N.` or `N)`) whose first word (leading `*`, `_`, `[`, `(` and backtick and trailing `:`, `,`, `.`, `*`, `_`, `]`, `)` and backtick stripped, case-insensitive) is `blocker` or `major`, and no `## Verified` entry without a severity word (a first word other than `blocker`, `major` or `nit`, or a non-blank line that is not a list item and does not start with whitespace, except a line that is just `none`; an empty section is met) (`complete done` recomputes this from the file; the ledger keys alone are not enough), `skip` needs `council skipped`; the last `council done` line after the last `merged` line stays unmet when it is `verdict=fix`, even when a `council skipped` line follows it.
6. `checks/<RUN_BRANCH HEAD sha>.md` exists (written by `finish`) and records `exit 0` for every required command, collected by the shared helper `scripts/checks.sh` (sourced by `finish` and `complete`); the last `run checks` line follows the last `merged` line, its sha is the `RUN_BRANCH` HEAD and `failed` is 0. A brief `## Checks` item or a specialist `## Verify` item is a command when it is wholly one backticked span, else through the separator rule, and an item that is neither wholly backticked nor has a ` - ` + backtick separator is run as written (the whole item text); a plan node `## Acceptance` item yields a command only through the text between its last ` - ` + backtick separator and its final backtick (it must end in a backtick), so an Acceptance item that is wholly one backticked span has no command and is judged from the diff; an Acceptance item without a command is not run. `finish` runs each required command in a fresh clone of the final revision holding only tracked files and REPO's local branches (`main` resolves there), so a command that needs setup includes it, and counts one that modifies tracked files, or moves HEAD, as failed.

### Finish

`finish <run-dir>` runs the required commands (brief `## Checks`, every plan node `## Acceptance` command, each routed specialist's `## Verify`) each in a throwaway clone at the `RUN_BRANCH` HEAD that holds REPO's local branches and only tracked files, writes `checks/<sha>.md`, logs `run checks sha=<sha> failed=<n>`, then logs `run done` when `complete done` finds nothing unmet, else `run incomplete reason=requirements`. It writes `outcome.md` and prints `OUTCOME=done|incomplete`. An incomplete run is recovered through a plan revision, never by a commit made by hand on `RUN_BRANCH` (check 3 refuses a commit that is not a plan node landing, for good): `run resume`, `plan revised`, a fresh planner with `PLAN_FEEDBACK` set to the unmet lines of `outcome.md`, the new plan nodes queued and landed, the council decision and `finish` again. A stale acceptance item (a merged plan node's `## Acceptance` command that fails at the final revision only because a later plan node, as its goal states, changed the behaviour the command checks) is rewritten by the revising planner in the merged plan node's file so it checks the current behaviour at least as strictly and still ends in a command, and that plan node stays merged; the planner never deletes such an item, never turns it into a diff-judged item, and never rewrites a failing item whose behaviour no later plan node changed on purpose, which is a defect fixed by a new plan node.

### Usage budgets

Usage budgets (tokens or cost) are not enforced. No token or cost accounting reaches the run dir: agent output schemas carry no usage, and the README "Cost and time" numbers were measured by hand.

## Agents

All agents: `structured: true`, `spawns: ""` except council-chair, explicit `tools`, `model: "@<role>"`, `autoloadSkills` where listed.
Every agent writes prose to files in the run dir and yields only the JSON below.

| Agent | tools | autoloadSkills | spawns |
|---|---|---|---|
| node-planner | read, grep, glob, bash, write | node-spec | "" |
| node-implementer | read, grep, glob, bash, edit, write | node-spec | "" |
| node-reviewer | read, grep, glob, bash, write | node-spec | "" |
| council-chair | read, grep, glob, bash, write, task | node-council | council-seat-1, council-seat-2, council-seat-3 |
| council-seat-N | read, grep, glob, bash, write | (none) | "" |

Optional context keys, omitted when they do not apply (never passed as `none`): `SPECIALISTS=<run-dir>/specialists` for node-planner and council-chair; `SPECIALIST=<abs path of the specialist file>` for node-implementer and node-reviewer; `POLICY=<run-dir>/policy.md` for node-planner and council-chair, when meta.env has `POLICY`; `FOCUS=<text>` for node-reviewer, on a focus reviewer only. node-planner always gets `MODE=direct|investigate|plan`, and `SCOUTS` (the scout directory) for every mode except `direct`. The implementer's task item may also carry the `task` tool's per-item `model` (see "Project configuration"). Fix plan nodes written by the chair carry a `## Review` section like any plan node.

Isolation: an implementer works only in its own checkout (its working directory) and translates any absolute path in its plan node to that checkout.
The reviewer runs acceptance commands only in a throwaway worktree, never in its starting directory, which is the main checkout.

### Output schemas

node-planner:
```json
{ "status": "planned|needs-input|escalate",
  "questions": ["string"],
  "nodes": [{ "id": "NN-slug", "deps": ["NN-slug"], "wave": 1 }] }
```

node-implementer:
```json
{ "status": "done|blocked", "report": "abs path to reports/NN-slug.md", "concerns": ["string"] }
```

node-reviewer:
```json
{ "verdict": "pass|fail",
  "scope": { "creep": ["string"], "shrink": ["string"] },
  "findings": [{ "severity": "blocker|major|nit", "file": "path", "line": 0,
                 "claim": "string", "evidence": "string" }],
  "escalate": { "level": "none|specialist|council", "focus": "string" },
  "review": "abs path to reviews/NN-slug-rK.md" }
```
Rule: `verdict` is `fail` when any blocker or major exists or `scope.creep`/`scope.shrink` is non-empty. `escalate.level` never affects `verdict`; `focus` is empty when `level` is `none`.
Focus reviewer N of round K: agent name `Rev<NN>r<K>f<N>`, `review` is `reviews/NN-slug-rK-fN.md`. The round's reviewers are the base reviewer and one per `FOCUS`; the round fails when any reviewer's recomputed verdict fails. Every reviewer gets `LEVEL=<LEVEL>`, the effective level from `policy review`.

council-seat-N:
```json
{ "findings": [{ "severity": "blocker|major|nit",
                 "category": "bug|security|creep|shrink|design|test",
                 "file": "path", "line": 0, "claim": "string", "evidence": "string" }] }
```

council-chair:
```json
{ "verdict": "clean|fix",
  "verified": [{ "seat": [1], "severity": "blocker|major|nit", "category": "string",
                 "file": "path", "line": 0, "claim": "string", "check": "how it was confirmed in code" }],
  "rejected": [{ "seat": [2], "claim": "string", "why": "string" }],
  "fix_nodes": ["abs path to nodes/NN-slug.md written for each verified blocker/major group"],
  "report": "abs path to council/verdict.md" }
```

## Run dir

`$NODE_LOOP_HOME` (default `~/.omp/node-loop`) `/<repo-slug>/<run-id>/`
- `repo-slug`: basename of `git rev-parse --show-toplevel`.
- `run-id`: `YYYYMMDD-HHMM-<goal-slug>` (goal slug: lowercase, `[a-z0-9-]`, max 32 chars).

| File | Writer | Reader |
|---|---|---|
| `goal.md` | run-init (user goal verbatim) | planner, chair |
| `meta.env` | run-init: `REPO=`, `BASE_BRANCH=`, `RUN_BRANCH=`, `BASE_SHA=`; plus `SPECIALISTS=<run-dir>/specialists` (printf %q) when project configuration is present; plus `POLICY=<run-dir>/policy.md` (printf %q) when `.node-loop/policy.md` is present | scripts, orchestrator |
| `specialists/*.md` (snapshot of the repo's `.node-loop/specialists/*.md`, only when configuration is present; fixed for the run even if a plan node edits the repo's copy) | run-init | `specialists route`, planner, chair, implementer, reviewer |
| `policy.md` (snapshot of the repo's `.node-loop/policy.md`, only when present; fixed for the run) | run-init | `policy` script, planner, chair |
| `scout/*.md` | scouts | planner only |
| `brief.md` (max ~150 lines: conventions, commands, architecture map, and a `## Checks` section: one backticked command per `- ` item, run by `finish`) | planner | every agent |
| `plan.md` (goal restated, node table, waves, risks) | planner | user, orchestrator |
| `nodes/NN-slug.md` | planner (and chair for fix nodes) | implementer, reviewer |
| `contracts.md` (append-only, `## NN-slug` sections) | orchestrator on merge | implementers of dependent nodes, own deps' sections only |
| `reports/NN-slug.md` (append-only, `## Round K`) | implementer | reviewer, next implementer |
| `reviews/NN-slug-rK.md` (review package: log, stat, diff -U10) | review-package | reviewer |
| `reviews/NN-slug-rK.patch` (plain diff base..branch) | review-package | next implementer on kickback |
| `reviews/NN-slug-rK-leak.patch` (tracked diff of a leak into REPO, when one happens; the leaked changes are stashed as `node-loop-leak-NN-slug-rK`) | leak-check | user, orchestrator |
| `reviews/NN-slug-rK.json` | orchestrator (reviewer verdict) | orchestrator |
| `reviews/NN-slug-rK-base.md` (copy of the round's review package made once before any reviewer runs; the source of every focus copy, so resume re-makes missing focus copies from it) | orchestrator | orchestrator |
| `reviews/NN-slug-rK-fN.md` (copy of `reviews/NN-slug-rK-base.md` for focus reviewer N, so it holds no other reviewer's `## Review`) | orchestrator | focus reviewer N |
| `reviews/NN-slug-rK-fN.json` (focus reviewer N's verdict) | orchestrator (reviewer verdict) | orchestrator |
| `council/seat-N.json`, `council/verdict.md` | chair | orchestrator, user |
| `parking.md` (append-only: out-of-fence ideas) | any agent | user at the end |
| `checks/<sha>.md` (every required command's source, command, exit code and output tail at `RUN_BRANCH` HEAD `<sha>`) | `finish` | user, orchestrator |
| `outcome.md` (line 1 `done` or `incomplete`, one `- <reason>` line per reason, `Checks log:` line) | `finish` | orchestrator, user |
| `ledger.md` | `scripts/ledger` only | orchestrator, forge, node-reviewer (the id's `escalate` lines) |
| `report.md` | orchestrator at finish | user |

## Plan node file (`nodes/NN-slug.md`)

`NN` is two digits, ordered by wave then dependency. Sections, in order, exact headings:

```
# NN-slug: <one-sentence goal>
## Goal
## Fence
- path/exact.ts            exact file
- src/auth/                directory prefix: everything below
- src/**/*.test.ts         bash pattern; * also matches /
## Out of scope
## Contract
Consumes: <interfaces from deps' contracts.md sections, or "none">
Exposes: <interfaces later nodes rely on, or "none">
## Acceptance
- [ ] checkable statement - `exact command proving it`
## Review
standard | specialist | council
- focus (one `- ` item per focus; only under specialist or council)
## Depends on
NN-slug, NN-slug | none
## Specialist
<specialist name | none>
```

`## Review` is optional, between `## Acceptance` and `## Depends on`: first non-blank line outside HTML comments is the declared level (`standard`, `specialist` or `council`; missing section = `standard`), `- <focus>` items are the focuses. See "Planning and review depth".

`fence-check` reads only the list items under `## Fence` (first token of each `- ` line); with a heading argument it reads that section instead.

`## Specialist` is optional and last. It holds one line: a specialist name from `$SPECIALISTS` or `none`. It is written only in runs whose meta.env has `SPECIALISTS`; a missing section or `none` means the generic implementer, exactly as without configuration.

Acceptance commands and every path are repo-relative and run from the root of the implementer's checkout: no absolute path, no `cd`.

## Ledger grammar (`ledger.md`)

One event per line, written only by `scripts/ledger`:

```
<ISO-8601 UTC, seconds, Z> <subject> <event>[ key=value]...[ -- free text]
```

- Values contain no spaces; free text after ` -- ` is display-only, except the required `escalate` text (the focus).
- Subjects: `run`, `scout`, `plan`, `council`, `seat-1`, `seat-2`, `seat-3`, or a plan node id matching `^[0-9]{2}-[a-z0-9-]+$`.

| Subject | Events (keys) |
|---|---|
| run | `start` (branch, base), `done`, `incomplete` (reason=elapsed\|requirements; text = first reason), `resume`, `checks` (sha=<7-40 lowercase hex>, failed=<n>), `dirty` (wave, paths=<count>; text names the stash, written by scouts, planner or orchestrator) |
| scout | `start` (n), `done` |
| plan | `start`, `done` (nodes, waves), `approved`, `revised`, `route` (mode, min) |
| plan node | `queued` (wave, deps=a,b or deps=-), `implement` (round, agent), `review` (round), `fence` (round, paths=<count>, text=<comma-joined paths>), `fail` (round, blockers, majors), `pass` (round), `merged` (commits=a1b2c3d..d4e5f6a), `blocked` (round), `depth` (level, min, reviewers), `escalate` (round, level) |
| council | `start`, `verify`, `done` (verdict=clean\|fix, blockers), `skipped` (no keys; text = reason) |
| seat-N | `start`, `done` (findings) |

`round` starts at 1. A `fail`/`fence` event is a kickback; the next `implement` carries `round+1`. Cap: `## Rounds` (default 4, so three kickbacks); `ledger` refuses an `implement` with a round above it (exit 1, `ledger: refused: limit rounds ...`), and a plan node that fails its last round is written `blocked`. `ledger` exits 0 on append, 1 on a refusal by a gate (see "Limits and completion"), 2 on an invalid line or a ledger lock held too long. A `run` `blocked` event and a plan node ruling event do not exist: `ledger` exits 2 on them.

Value sets: `route` mode and min are in `direct|investigate|plan` (text = reason); `depth` level and min are in `standard|specialist|council`, reviewers is an integer >= 1; `escalate` level is `specialist|council` and its text (the focus) is required: `ledger` exits 2 on an `escalate` with no text or whitespace-only text, since a level raise without a focus can never resolve. `depth` is written after `queued` and again after every `escalate`; `route` is written at the start of step 3 and again when the planner escalates. `council skipped` replaces the council's `start`/`done` events for the run.

A `fence` also covers a leak into REPO found by `check-result`'s leak check; its paths are the leaked ones.

Example:
```
2026-10-26T14:02:11Z run start branch=node-loop/20261026-1402-auth base=3f2a9c1 -- add magic-link login
2026-10-26T14:05:40Z plan done nodes=3 waves=2
2026-10-26T14:07:02Z plan approved
2026-10-26T14:07:03Z 01-schema queued wave=1 deps=-
2026-10-26T14:07:04Z 01-schema implement round=1 agent=Impl01
2026-10-26T14:12:30Z 01-schema review round=1
2026-10-26T14:14:10Z 01-schema fail round=1 blockers=1 majors=0 -- token not hashed
2026-10-26T14:14:12Z 01-schema implement round=2 agent=Impl01b
2026-10-26T14:20:00Z 01-schema pass round=2
2026-10-26T14:20:05Z 01-schema merged commits=a1b2c3d..d4e5f6a
```

## Scripts (`skills/node-loop/scripts/`, bash + git, `set -euo pipefail`, no other deps)

| Script | Usage | Output / exit |
|---|---|---|
| `preflight` | `preflight` | prints `ok` or each problem + `Run: exitnode setup`; exit 1 on problems |
| `run-init` | `run-init "<goal>"` (in target repo) | refuses dirty tree or detached HEAD; creates run dir + `RUN_BRANCH=node-loop/<run-id>` from HEAD and checks it out; writes `goal.md`, `meta.env`, empty files; ledger `run start`; prints run dir abs path |
| `ledger` | `ledger <run-dir> <subject> <event> [k=v...] [-- text]` | validates subject/event/keys against the grammar, then asks `require` whether the line may be appended, all under the lock `<run-dir>/.ledger.lock`; appends; exit 0 appended, 1 refused (one `ledger: refused: <reason>` line per reason on stderr, nothing appended), 2 invalid line or lock not taken within 30 seconds |
| `fence-check` | `fence-check <node-file> <base> <head> [heading]` | prints each changed path outside the list items under `## <heading>` (default `Fence`); exit 1 if any, 0 if clean |
| `review-package` | `review-package <run-dir> <node-id> <round> <base> <head>` | writes `reviews/<id>-r<round>.md` and `.patch`; prints the `.md` path |
| `leak-check` | `leak-check <run-dir> <node-id> <round>` | REPO clean: exit 0, silent; leak: writes `reviews/<id>-r<round>-leak.patch`, prints the leaked paths, stashes them as `node-loop-leak-<id>-r<round>`; exit 1 on leak, 2 on usage or input error |
| `check-result` | `check-result <run-dir> <node-id> <round> <base> <head>` | runs `leak-check`, then `fence-check` on `base..head`; when `specialists route` prints `SPECIALIST=`, also `fence-check <that file> <base> <head> Owns`; on a violation writes one `fence` ledger line for the sorted, de-duplicated union of paths, captures `reviews/<id>-r<round>.patch`, prints the paths; exit 0 clean, 1 violation (kick back), 2 usage or input error or stash failure or `specialists route` exit 1 |
| `pre-dispatch` | `pre-dispatch <run-dir> <wave>` | REPO clean: exit 0, silent; dirty: stashes everything as `node-loop-orchestrator-wave<W>`, writes `run dirty wave=<W> paths=<count>`, prints the paths, exit 0; exit 2 on usage or failed stash |
| `specialists` | `specialists check <specialists-dir> <repo-root>`, `specialists models <specialists-dir>`, `specialists route <run-dir> <node-id>` | see "Project configuration"; exit 0 ok, 1 problem, 2 usage |
| `policy` | `policy check <policy-file>`, `policy plan <run-dir> <route>`, `policy review <run-dir> <node-id>`, `policy council <run-dir>`, `policy limits <run-dir>` | reads `POLICY` from `<run-dir>/meta.env`; with no `POLICY` key it reads `<run-dir>/policy.md` when that file exists, else uses the lowest floors and default limits. `check`: one problem per line; exit 0 silent when valid, 1 on problems, 2 on usage or missing file. `plan`: prints `MODE=<max(route, floor)>` and `MIN=<floor>`; exit 0, 2 on usage, unknown route or invalid snapshot. `review`: effective level = max(declared, floor, highest `escalate` level for the id in `ledger.md`); prints `LEVEL=`, `MIN=`, `REVIEWERS=<1 + distinct focuses>`, then one `FOCUS=<text>` per distinct focus (`## Review` items, then escalate texts in ledger order; duplicate focuses are dropped, first occurrence wins); exit 1 with a stderr message on an invalid declared level or a focus/level mismatch, 2 on usage, bad id or missing plan node file. `council`: prints `run` when any `nodes/*.md` resolves to `council`, else `skip` (no plan nodes: `skip`); exit 1 when any plan node fails `review`, 2 on usage. `limits`: prints `ROUNDS=<n>`, `CONCURRENCY=<n>`, `ELAPSED=<minutes>`, `COUNCILS=<n>` (defaults 4, 4, 240, 2); exit 0, 2 on usage, missing run dir, missing `POLICY` file or invalid snapshot |
| `require` | `require <run-dir> <subject> <event> [k=v...]` | read-only limit gate called by `ledger` (see "Limits and completion"); stdout one reason per line (`limit rounds:`, `limit concurrency:`, `limit elapsed:`, `limit councils:`, `round order:`, or the `unmet:` lines of `complete`); exit 0 allowed, 1 refused, 2 usage or input error. Events with no gate exit 0 without reading the policy |
| `complete` | `complete pass <run-dir> <node-id> <round>`, `complete done <run-dir>` | read-only gates called through `require`; stdout one `unmet: <reason>` line per problem (verdict files of the round; done requirements 1-6); exit 0 met, 1 unmet, 2 usage or input error |
| `finish` | `finish <run-dir>` | runs the required commands at `RUN_BRANCH` HEAD, each in a throwaway clone, writes `checks/<sha>.md` and `outcome.md`, logs `run checks` then `run done` or `run incomplete reason=requirements`; stdout the `unmet:` lines then `OUTCOME=done\|incomplete`; exit 0 done, 1 incomplete, 2 usage or input error (including a brief without a `## Checks` command) |

`sections.sh` is sourced, not executable (`. "$SCRIPT_DIR/sections.sh"`): `section <file> <heading>` (lines after `## <heading>` up to the next `## `, HTML comments skipped), `first_line <file> <heading>`, `items <file> <heading>` (full text of each `- ` item outside HTML comments, `- ` stripped, trimmed). `specialists` and `policy` source it; no script has a second section parser.

## Orchestrator flow (owned by `skills/node-loop`)

1. `preflight`; stop on failure.
2. `run-init`; resume instead when the user says resume: rebuild `todo` from `ledger.md`.
3. Choose the route (see "Planning and review depth"): run `policy plan <run-dir> <route>`, ledger `plan route mode=<MODE> min=<MIN> -- <reason>`. Scouts (bundled `scout`, parallel, read-only) write `scout/*.md`, except for `MODE=direct`, which has no scouts. In a run with `SPECIALISTS`, scout areas come from the specialists whose `## Owns` the goal touches.
4. `node-planner` writes `brief.md`, `plan.md`, `nodes/*.md`; its context carries `MODE`, `SCOUTS` (not for `direct`), `SPECIALISTS=<run-dir>/specialists` when meta.env has it and `POLICY=<run-dir>/policy.md` when meta.env has it. Planner `status: escalate` (only with `MODE=direct`) re-routes to `investigate`: ledger a new `plan route`, run scouts with the planner's questions, start a fresh planner. After planning, the orchestrator runs `specialists route <run-dir> <node-id>` and `policy review <run-dir> <node-id>` on every plan node; exit 1 from either (unknown specialist, or a name in a run without `SPECIALISTS`; invalid declared level or focus/level mismatch) starts a fresh planner with `PLAN_FEEDBACK` set to the error. As each plan node is queued it writes `queued`, then `depth level=<LEVEL> min=<MIN> reviewers=<REVIEWERS>`. The orchestrator posts the plan to the user as information and continues without waiting; ledger `plan approved` marks it final. Planner `needs-input` questions still wait for answers.
5. Before each wave: `pre-dispatch` leaves REPO clean; any dirt is stashed as `node-loop-orchestrator-wave<W>` and recorded as `run dirty`, attributed to the scouts, planner or orchestrator. Per wave: dispatch one `node-implementer` per ready plan node, `isolated: true`, in `task` calls that keep the plan nodes in flight within `## Concurrency` (`ledger <id> implement` refuses with `limit concurrency` otherwise; the rest wait for a slot). Context field: run dir, node path, brief path, report path, dep contract sections, and on round > 1 the previous `.patch` and review paths. For each plan node the orchestrator runs `specialists route <run-dir> <node-id>`; when it prints `SPECIALIST=<path>` the implementer's context also carries `SPECIALIST=<path>`, and when it prints `MODEL=<model>` the implementer's task item sets the `task` tool's per-item `model` field to it. Without route output, nothing is added and the generic implementer runs as before.
6. On each result: `scripts/check-result` (blocked results included), which runs `leak-check` first (exit 1: a leak into REPO, stashed as `node-loop-leak-<id>-r<K>` and recorded as `fence`) and then `fence-check` on `branchBaseSha..branchName`; when `specialists route` prints `SPECIALIST=`, it also runs `fence-check` on that specialist file with heading `Owns`, and the kickback paths are the sorted, de-duplicated union of both checks in one `fence` ledger line. Exit 1 on any of them is an automatic kickback with `FENCE_VIOLATIONS`, no reviewer; exit 2 (including `specialists route` exit 1) stops the run for a human; else `review-package`, then review resolution: `policy review <run-dir> <id>` gives `LEVEL`, `REVIEWERS` and the `FOCUS=` lines, and the package is copied once to `reviews/<id>-r<K>-base.md` before any reviewer runs. The orchestrator dispatches the base `node-reviewer` (not isolated, reads package + node + report; its task item gets `LEVEL=<LEVEL>`, and `SPECIALIST=<path>` when route printed it) and, for each focus, a focus reviewer `Rev<NN>r<K>f<N>` with `LEVEL=<LEVEL>` and `FOCUS=<text>`, reading its own copy `reviews/<id>-r<K>-f<N>.md` (made from the base copy, never from the package a reviewer has appended to) and writing `reviews/<id>-r<K>-f<N>.json`. A reviewer output with `escalate.level` other than `none` is logged as `escalate`, then `policy review` runs again and a `depth` line is written; its focus, like any focus without a verdict, is dispatched as one more focus reviewer before the round lands. The round fails when any reviewer's recomputed verdict fails; `fail` blockers and majors are summed across reviewers.
7. Pass: cherry-pick the branch commits onto `RUN_BRANCH`, append Exposes to `contracts.md`, ledger `merged`. Cherry-pick conflict = kickback on the new base with `CONFLICT_PATHS`.
8. Fail: while round < `## Rounds`, a new fresh `node-implementer` (never revive the old agent), round+1. It gets exactly one findings key: `PREV_VERDICT` (review fail; the comma-joined list of the failing verdict JSON paths), `FENCE_VIOLATIONS` (fence, ownership or leak), `CONFLICT_PATHS` (cherry-pick conflict), or none for an empty diff; plus `PREV_PATCH` when a diff exists; plus the same `SPECIALIST` and `model` as round 1. Nits never kick back; they go to `report.md`.
9. A plan node that fails round `## Rounds` is `blocked` (ledger `blocked round=K`) and nothing of it lands; plan nodes that depend on it never start. The run goes on with the plan nodes that can still land and ends incomplete at step 11, because `complete done` lists the unmerged plan node. No agent ruling lands failed work.
10. All plan nodes merged: `policy council <run-dir>` decides. `skip` (no plan node resolves to `council`, or no plan nodes): ledger `council skipped -- <reason>` and go to step 11. `run`: `council-chair` (not isolated) reviews `BASE_SHA..RUN_BRANCH`; its context carries `SPECIALISTS` and `POLICY` when meta.env has them. `verdict: fix` → its fix nodes (each with a `## Review` section, and `## Specialist` in a run with `SPECIALISTS`, routed with `specialists route` like any plan node) enter the loop as a new wave, then the council runs again while `council start` is allowed; once the `## Councils` limit (default 2) of `council done` lines is reached, `council start` is refused with `limit councils` and the run goes to step 11, which ends incomplete (`complete done` lists the `fix` verdict). A `council start` refused for `limit elapsed` reaches the orchestrator as a chair `verdict: fix` with empty `fix_nodes`; it then logs `run incomplete reason=elapsed`. A `policy council` exit 1 stops the run for a human.
11. Run `finish <run-dir>`, which runs the required checks at the final revision and logs `run done` or `run incomplete reason=requirements`. Write `report.md` with seven sections in this order: `## Result` (names the route and the council verdict or `skipped`), `## Decisions` (the ledger's `plan route`, `depth`, `escalate` and `council skipped|done` lines), merged plan nodes, `## Outcome` (the contents of `outcome.md`), nits, parking and council result.

Progress: the orchestrator mirrors the ledger into the omp `todo` list (phases Scout, Plan, Wave N with one item per plan node, Council, Finish) and posts a 3-line status every ~5 minutes during long waves.

## Extension (`extensions/node-loop/`)

- `input` hook, interactive and RPC sources (`omp -p` print mode fires no input hook, so headless and scripted runs use `/skill:node-loop <goal>`): if trimmed text's first word is exactly `exitnode`:
  - `exitnode setup` → run setup, `handled: true`
  - `exitnode view` → start forge, open browser, `handled: true`
  - `exitnode` or `exitnode <rest>` → return `{ text: "/skill:node-loop <rest>" }`
- `/exitnode [setup|view|<goal>]` slash command: same routing.
- Setup: one picker per role in the roles table; choices come from `omp models --json` (the catalog `--model` resolves against), so every offered id is one omp accepts. If that command cannot be read, setup stops and says so. Author defaults are offered only when that catalog lists them for the user. Shared-provider review and repeated council models produce a warning in the confirm, never a block. Current value preselected; then isolation settings; one summary confirm; writes global settings only after confirm. The settings registry is imported dynamically, and when it or a write method is missing, setup prints the exact config lines instead.
- Forge: `startForge(): Promise<{ url: string }>` exported from `forge/server.ts`; idempotent (second call returns the running URL).

## Forge view

- Server: `127.0.0.1`, port 4747 or next free; `GET /` page, `GET /state` JSON, `GET /events` SSE pushing the full state JSON on every ledger change (fs.watch with 1 s poll fallback).
- Run selection: newest-modified `ledger.md` under `$NODE_LOOP_HOME/*/*/`; switches automatically when a newer run appears.
- State JSON: `{ run: { id, repo, goal, status: none|running|done|incomplete }, plan: { status, route: direct|investigate|plan|null }, nodes: [{ id, wave, deps, status: queued|pouring|review|kickback|passed|merged|blocked, round }], council: { status: pending|running|verify|clean|fix|skipped, seats: [{ n, status, findings }] }, updatedAt }`. Plan node events `depth` and `escalate` are accepted and do not change node status; `run incomplete` sets run status `incomplete`, `run resume` returns it to `running`, `run checks` changes nothing but `updatedAt`; `plan route` sets `plan.route`; `council skipped` sets council status `skipped`.
- Page: single self-contained HTML (inline CSS/JS/SVG, no network). Flat black background. Plan nodes as channels left→right by wave with dependency joins. Running node: molten metal flowing along its channel with a standing glow at the pour front. Passed/merged: cooled grey. Kickback: metal recedes, glow flickers red, re-pours. Council: three crucibles filling as seats finish. Route `direct`: the scout lane reads `skipped`. Council skipped: label `COUNCIL SKIPPED`, crucibles read `skipped`, seat→ship links filled. `prefers-reduced-motion`: static glow, no flow.

## Tests

- `bash tests/run` runs every `tests/*.test.sh`; `bash tests/run tests/<name>.test.sh` runs one file. Exit 0 when all pass.
- `tests/lib.sh` holds the helpers. One `tests/<script>.test.sh` per script under test (including `tests/require.test.sh`, `tests/complete.test.sh` and `tests/finish.test.sh`), plus `tests/paths.test.sh` for execution paths (route, review level, escalation and council skip flows, and the limit and completion flows across scripts: failure, recovery and completion); a test file starts `set -euo pipefail`, sources `lib.sh`, defines `test_*` functions and ends with `run_tests`.
- Every repo, run dir and `NODE_LOOP_HOME` lives under a `mktemp` directory; `omp` is always a stub; tests never touch `~/.omp`, the user's git config or this checkout.
- Scripts under test are called by absolute path, with the temp repo as working directory where the script needs one.
