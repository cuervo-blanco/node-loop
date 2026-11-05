# node-loop

node-loop is a plugin for [omp](https://github.com/can1357/oh-my-pi), a terminal coding agent.
You give it a goal, and it runs a loop of agents that plan, build and review the change in your repo.
Scouts map the repo, and a planner cuts the work into small **plan nodes**.
Each plan node is built in its own isolated checkout and reviewed by a different model until the review passes.
The route decides how much planning a goal gets, and each plan node's review level decides how much review it gets.
When every plan node has merged, a council of three models reviews the whole branch, but only if some plan node is at the `council` review level.

## Before you start

- **omp 18.11.1 or newer.** Full runs were tested on 18.12.2; 18.11.1 was only checked for loading the extension and reading its settings.
- **git**, and a repo with at least one commit and a clean working tree.
- **bash.** macOS and Linux work; Windows is not supported.
- **Model access.** At least one omp provider you are signed in to. Two providers give cross-provider review; with one, review is same-provider.

## Quick start

In omp, run:

```text
/marketplace add exit-node/node-loop
/marketplace install node-loop@exit-node
```

Restart omp, then run:

```text
exitnode setup
exitnode add magic-link login to the API
```

`exitnode setup` picks a model for each role and writes the global settings listed under "What setup changes".

| Type | What it does |
|---|---|
| `exitnode <goal>` | Start a run in the current repo |
| `exitnode resume` | Continue the latest run after a restart |
| `exitnode setup` | Pick a model for each role and turn on isolation (rerun any time) |
| `exitnode view` | Open the live forge view in your browser |

`exitnode` only triggers as the first word of a prompt; `/exitnode ...` works too.

## How it works

```mermaid
flowchart LR
  G[goal] --> Q{route}
  Q -- direct --> P[planner]
  Q -- investigate --> S[scouts] --> P
  Q -- plan --> S
  P --> I[implementer per plan node, isolated] --> F{fence check}
  F -- outside fence --> I
  F --> R[reviewer, other model]
  R -- fail, bounded by the Rounds limit --> I
  R -- pass --> M[merge to run branch]
  M -- council-level plan node --> C[council: 3 seats + chair] --> D[report]
  M -- no council-level plan node --> D
  C -- verified blockers --> I
  D --> X{finish: required checks at the final revision}
  X -- all gates pass --> Y[run done]
  X -- otherwise --> Z[run incomplete, resumable]
```

- **Plan node.** One change small enough for one agent to build and one reviewer to pass or fail from the diff.
- **Wave.** Plan nodes whose dependencies have all passed; they run in parallel.
- **Fence.** The files a plan node may touch. Changes outside it fail automatically, and good ideas outside it go to `parking.md`.
- **No approval wait.** The plan is posted for you to read and the run keeps going; interrupt any time to change it.
- **Fresh agents.** A failed review sends the work to a new implementer that reads the findings, not the old conversation.
- **Council.** For plan nodes at the `council` level, three models review the branch blind after everything has merged. The chair checks every finding against the code; one verified blocker is enough, with no voting.
- **Isolated work.** Each implementer works on its own branch, and nothing is pushed.
- **Done means done.** A run is done only when the gates pass: every plan node merged, every review valid, the council clean and the required checks green at the final revision. Otherwise it ends `incomplete` with the reasons in `outcome.md`, and `exitnode resume` can continue it.

## Planning and review depth

A run spends effort in proportion to the goal. Two choices decide how much: the **route** (how much planning) and the **review level** of each plan node (how much review).

Routes, from lightest to heaviest:

- `direct`: the goal is already scoped (it names the change and how to check it). No scouts; the planner writes one plan node.
  If the planner finds an open question, it escalates and the run switches to `investigate`.
- `investigate`: the cause or approach is unknown. Scouts answer the open questions and the planner records `## Findings`.
  When the findings show no code change is needed, the run ends with no plan nodes.
- `plan`: understood work with several dependent parts. Scouts map the repo and the planner cuts waves of plan nodes.

Review levels, each including the one before:

- `standard`: the required checks (fence and leak checks, the acceptance commands, the `## Checks` commands of the brief, a specialist's `## Verify`) plus one independent reviewer. The same commands run once more at the final revision before the run can be done. This is the minimum for every plan node, so no code change merges unreviewed.
- `specialist`: `standard` plus one more reviewer for each named focus, such as security or data loss.
- `council`: `specialist` plus the three-seat council over the whole branch after every plan node has merged. The council runs only when some plan node is at this level; otherwise the run logs `council skipped` and finishes.

The planner picks the route and a level for each plan node from the risk of the change, never below the minimums in your policy file (see "Policy file" under "Project configuration").

Escalation only raises depth, never lowers it:

- A `direct` planner that finds an open question moves the run to `investigate`.
- A reviewer that sees a risk outside its brief can ask for a `specialist` focus review or for the `council`; the focus is reviewed in the same round.
- You can escalate by interrupting and naming the plan nodes. The new focus is reviewed wherever the plan node stands; for a plan node already merged, a reviewer checks its landed commit on the run branch before the run finishes, and a failing review sends it back for rework.

Decisions are recorded, not silent: `ledger.md` holds a `plan route` line, a `depth` line per plan node, every `escalate` line and `council skipped` or the council's result; the final report repeats them under `## Decisions`.

## Cost and time

These numbers come from three small test runs on one Mac, using Anthropic and OpenAI Codex, with a todo-list goal.
They are examples, not promises; your numbers depend on goal size, repo size and providers.

| Run | Plan nodes | Wall time | Cached input tokens | Output tokens |
|---|---|---|---|---|
| A | 2, no kickback | 16 min | about 4.1 M | about 66 K |
| B | 1, one review kickback | 9 min | about 3.3 M | about 49 K |
| C | 1, one review kickback | 10 min | about 3.7 M | about 48 K |

Every agent counts: scouts, planner, implementers, reviewers and the council.
Direct routes skip the scouts, and runs with no `council`-level plan node skip the council, so both cost less.
Measure your first run before you budget for more.

Four limits bound a run, set in your policy file (see "Policy file" under "Project configuration"):

- `## Rounds`: implementer rounds per plan node (default 4). A plan node that fails its last round is `blocked`, nothing of it lands, and the run ends `incomplete`.
- `## Concurrency`: plan nodes in flight at once (default 4).
- `## Elapsed`: minutes per session, counted from the last `run start`, or from a `run resume` directly after an `incomplete` run (default 240). When it runs out the run ends `incomplete`; raise it in the run's `policy.md` and resume to continue.
- `## Councils`: council runs per run (default 2).

There is no usage budget: node-loop does not cap tokens or cost, because no token or cost accounting reaches the run directory. The numbers above were measured by hand.

## What a run changes in your repo

- Your checkout switches to a `node-loop/<run-id>` branch. Go back with `git switch <your-branch>`.
- Each implementer works on an `omp/task/*` branch. The final report lists the `git branch -D` commands to clean them up.
- Run state lives in `~/.omp/node-loop/` (set `NODE_LOOP_HOME` to move it).
- Nothing is pushed.

## Safety

Agents run shell commands with your permissions, and the acceptance commands the planner writes run unattended.
Commit anything you cannot lose before a run.
Read `plan.md` first when the goal touches deployment, credentials or data.
Verify commands in `.node-loop/specialists/` run unattended, like acceptance commands, with your permissions from the repo root.
Review them as you would a CI script before you commit them.

## What setup changes

`exitnode setup` writes to your global omp config, `~/.omp/agent/config.yml`:

- `modelRoles`: one entry for each of the seven node-loop roles (`node-*` and `council-seat-*`).
- `task.isolation.enabled: true`, `task.isolation.merge: branch`, `task.isolation.apply: false`.

The isolation settings apply to every omp subagent task in every session, not only node-loop runs.
To go back to omp's defaults:

```bash
omp config reset task.isolation.enabled
omp config reset task.isolation.merge
omp config reset task.isolation.apply
```

Then delete the `node-*` and `council-seat-*` lines under `modelRoles` in `~/.omp/agent/config.yml`.

## Project configuration

Optional.
You can tell node-loop how your repo is divided into modules by committing one file per module in your repo:

```
.node-loop/specialists/<name>.md
```

`<name>` is lowercase letters, digits and hyphens, for example `billing`; a specialist cannot be named `none`, because that value in a plan node means no specialist.
Write each heading exactly as `## Owns`, with one space after `##`.
A specialist is the implementer for one module: it gets the module's description, its docs and its own checks.
Commit the files; an untracked file makes the run refuse a dirty working tree.

Example, `.node-loop/specialists/billing.md`:

```markdown
# billing: invoices and payment provider calls

## Responsibilities

Creates invoices and talks to the payment provider.
Amounts are integer cents; never use floats.

## Owns

- `src/billing/`
- `tests/billing.test.ts`

## Docs

- `docs/billing.md`

## Verify

- `npm test -- billing`

## Model

anthropic/claude-sonnet-5-5
```

The first line is `# <name>: <one-line summary>`.
Then only these headings, each at most once:

- `## Responsibilities` (required): what the module does and the rules it keeps.
- `## Owns` (required): one `- ` item per path the specialist may change: a file, a directory ending in `/`, or a pattern where `*` also matches `/`.
- `## Docs` (optional): repo paths of docs to read first; each must exist.
- `## Verify` (optional): one backticked command per item, run from the repo root.
- `## Model` (optional): `provider/model-id`, optionally `:level`, for this specialist's implementers.

How a run uses it:

- The run copies the files once at the start. Edits to them during the run do not change that run.
- The planner gives each plan node one specialist, or none. A plan node with none runs exactly as without configuration.
- The implementer and reviewer of that plan node get the specialist file as focused context, and the planner and council chair get all of them.
- After the implementer finishes, every changed path must also match the specialist's `## Owns`, on top of the plan node's own fence. A stray path sends the plan node back.
- The `## Verify` commands are run as part of checking the plan node.

Model assignments use omp's per-call model, which needs three things:

- `omp config set task.perCallModel on`. It defaults to `off`.
- The model must be a value of one of your `modelRoles` entries (see "Models"). If `task.perCallModelAllow` is not empty, it must also be listed there.
- `task.agentModelOverrides` must not set `node-implementer`.

Preflight checks all of this and names what to fix (see Troubleshooting).
Without `.node-loop/specialists/` (or with no `.md` file in it), nothing changes: runs behave exactly as before.

### Policy file

Optional.
Commit `.node-loop/policy.md` to set the least planning and review every run in this repo gets.
Lines before the first `## ` heading are free text.
Only six headings exist, each optional and at most once, written exactly `## Planning`, `## Review`, `## Rounds`, `## Concurrency`, `## Elapsed` and `## Councils`, with one line of value under each.

Example, `.node-loop/policy.md`:

```markdown
Payments repo: never plan below `investigate`, never review below `specialist`.

## Planning

investigate

## Review

specialist

## Rounds

3

## Concurrency

2

## Elapsed

120

## Councils

2
```

- `## Planning`: `direct`, `investigate` or `plan`. A run never takes a lighter route than this.
- `## Review`: `standard`, `specialist` or `council`. Every plan node gets at least this review level.
- `## Rounds`: a positive integer, implementer rounds per plan node. Default 4.
- `## Concurrency`: a positive integer, plan nodes in flight at once. Default 4.
- `## Elapsed`: a positive integer, minutes per session. Default 240.
- `## Councils`: a positive integer, council runs per run. Default 2.
- A missing file or section means the lowest route and review level (`direct` and `standard`) and the default limits.
- The run copies the file once at the start; edits to the repo's file during the run do not change that run. To raise a limit for a run that stopped on one, edit the copy in the run directory (`policy.md`) and resume. The scripts read that copy even when meta.env has no `POLICY` key.
- Preflight checks the file only when it exists and prints `policy config invalid: <problem>` for each problem (see Troubleshooting).
- Without the file, nothing changes.

## Models

Each agent uses an omp model role, so you choose the models with `exitnode setup`.
Setup offers only models omp can resolve for you.

| Role | Used by | Example |
|---|---|---|
| `node-plan` | planner | `anthropic/claude-opus-5-5` |
| `node-implement` | implementer | `anthropic/claude-sonnet-5-5` |
| `node-review` | reviewer | `openai-codex/gpt-6.1-sol` |
| `node-chair` | council chair | `anthropic/claude-opus-5-5` |
| `council-seat-1..3` | council seats | one model from each provider you have |

The examples are the author's own picks; setup offers an author default only when you have that provider.
Put the reviewer on a different provider than the implementer.
Setup warns when the reviewer and implementer share a provider, or when council seats share a model.

## Uninstall

1. `omp plugin uninstall node-loop` (check the name with `omp plugin list`).
2. Revert the settings under "What setup changes".
3. Optional: `rm -rf ~/.omp/node-loop` to delete run history.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `exitnode` does nothing | Restart omp. The keyword works only as the first word, and a session that was already open does not load it. |
| `exitnode` does nothing under `omp -p` | `-p` skips the keyword hook. Headless and scripted runs use `omp -p '/skill:node-loop <goal>'`. |
| Preflight: `model role missing` | Run `exitnode setup`. |
| Preflight: `model role unresolved` | omp does not list that model for you (not signed in, or a typo). Run `exitnode setup` and pick from the list. |
| Preflight: `task.isolation.* is ...` | Run `exitnode setup`. If it still fails, a project config is overriding the global one. |
| Preflight: `specialist config invalid: ...` | A file in `.node-loop/specialists/` breaks the format. The text after the file name says what. See "Project configuration". |
| Preflight: `specialist model unresolved: ...` | omp does not list the model in that specialist's `## Model`. Check the spelling and that you are signed in to the provider. |
| Preflight: `specialist model not granted: ...` | The model is not the value of any `modelRoles` entry. Set a role to that model, for example with `exitnode setup`, or change the specialist's `## Model`. |
| Preflight: `specialist model not allowed: ...` | `task.perCallModelAllow` is not empty and lacks that model. Add it, or empty the list. |
| Preflight: `task.perCallModel is ...` | A specialist has a `## Model`, so run `omp config set task.perCallModel on`. |
| Preflight: `policy config invalid: ...` | `.node-loop/policy.md` breaks the format. The text after the prefix says what: an unknown heading, a repeated heading, or a value that is not one of the listed names. See "Policy file" under "Project configuration". |
| Preflight: `task.agentModelOverrides sets node-implementer` | That override conflicts with per-specialist models. Remove it with `omp config reset task.agentModelOverrides`, or remove the `## Model` lines. |
| Preflight: `git identity missing` | The target repo has no `user.name` or `user.email`. Run `git config user.name '<name>'` and `git config user.email '<email>'` in that repo. |
| Run refuses: dirty working tree | Commit or stash, including untracked files. |
| Run refuses: detached HEAD | `git switch <branch>` first. |
| Forge says no free port | Ports 4747 to 4767 are all taken. Close the other forge. |
| Forge page is empty | No run exists yet. Start one with `exitnode <goal>`. |
| `ledger: refused: limit ...` in a run | A limit stopped a step: `limit rounds` (a plan node used its `## Rounds`), `limit concurrency`, `limit elapsed` (also stops `council start`) or `limit councils` (the run used its `## Councils` limit, default 2). Raise the limit in the run's `policy.md` if you want more, then `exitnode resume`. |
| `ledger: refused: round order: ...` in a run | The orchestrator named a round out of sequence (`implement` must be the next round, `pass` the current one). An `implement` after a `review` line is always round R + 1, whether or not a `fail` line was logged; a last event `implement` keeps round R only when a `run resume` follows the plan node's last `implement` line (a re-dispatch after a resume), and is R + 1 otherwise. The orchestrator re-reads the plan node's ledger lines and continues with the round the reason names. Nothing was appended by the refusal. |
| `ledger` exits 2 with a lock message | Another writer held `<run-dir>/.ledger.lock` for about 30 seconds, or a killed process left it behind. Make sure no run is writing, remove that directory and `exitnode resume`. |
| Run ended `incomplete` | Read `outcome.md` in the run directory: it lists what was unmet (a plan node not merged, a failed review, a council `fix`, a failing required check, or `limit elapsed`), and `checks/<sha>.md` holds the output of each required command. A required command that modifies tracked files counts as failed. For `limit elapsed`, raise `## Elapsed` in the run's `policy.md` if you want more, then `exitnode resume`; the session clock restarts only when you resume directly after an `incomplete` run. For unmet requirements, never commit a fix by hand on the run branch: a commit that is not a plan node landing is refused for good. `exitnode resume`, then tell the orchestrator what to fix; it logs `plan revised`, a fresh planner writes the fix as new plan nodes, they land like any other, and the run finishes again. When a later plan node changed on purpose what a merged plan node's acceptance command checked, the planner instead updates that stale acceptance item in the merged plan node's file and the plan node stays merged. |
| Forge stops | The forge runs inside omp. Closing omp stops it. |

## Reporting issues

Open an issue at <https://github.com/exit-node/node-loop/issues> with the output of `omp --version`, the output of `scripts/preflight`, and the last 20 lines of the run's `ledger.md`.
Remove any secrets first.

## For contributors and agents

[`docs/CONTRACT.md`](docs/CONTRACT.md) is the source of truth for names, file layout, agent schemas, the ledger grammar and the loop's steps.
Skills live in `skills/`, agents in `agents/`, the keyword hook, setup and forge view in `extensions/node-loop/`.

Run the tests with `bash tests/run`, or one file with `bash tests/run tests/<name>.test.sh`.
They need only bash and git; `omp` is replaced by a stub, so they never touch `~/.omp` or your git config.
`tests/paths.test.sh` covers the execution paths: each route, each review level, escalation, the council running or being skipped, and the limit and completion flows (failure, recovery and completion). `tests/require.test.sh`, `tests/complete.test.sh` and `tests/finish.test.sh` cover the three gate and finish scripts.

## License

MIT
