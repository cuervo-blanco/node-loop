---
name: node-spec
description: Plan node spec for node-loop - what a plan node is, its fence, sizing rules and smells. Use when writing, sizing, implementing or reviewing a `nodes/NN-slug.md` plan node.
---

# Plan node spec

File format: [`template.md`](template.md) in this skill directory.

## What a plan node is

A plan node is the smallest change one fresh agent can implement and one reviewer can pass or fail from the diff alone.
"Fresh" means the agent starts with only `brief.md`, its plan node file, the `contracts.md` sections of its dependencies, and the plan node's specialist file when it has one.
Write every plan node so that context is enough.

Always say "plan node" or `nodes/NN-slug.md`, never bare "node", so nobody reads it as Node.js.

## Terms

- **fence**: the paths a plan node owns (`## Fence`) plus its `## Out of scope` list. The implementer changes only fenced paths; `scripts/check-result` lists every changed path outside it and catches any write that reached the main checkout.
- **creep**: a change the plan node did not ask for, inside or outside the fence. Ideas that occur along the way go to `parking.md`.
- **shrink**: a stub, a TODO, a weakened or skipped test, or an unmet acceptance item.
- **kickback**: a failed review, fence check, leak check or cherry-pick; a new, fresh implementer continues the plan node from the previous `.patch`.
- **wave**: the set of plan nodes whose dependencies have all merged; they run in parallel.
- **specialist**: a module of the repo described by `.node-loop/specialists/<name>.md`, with `## Responsibilities` and the `## Owns` paths it may change. A plan node names at most one in its optional last section `## Specialist` (a name, or `none`), only in runs with specialists.
- **review level**: how much review a plan node's diff gets, one of `standard < specialist < council`, declared in its `## Review` section and raised by the configured minimum or an escalation. See "Review level".
- **focus**: one risk area named by a `- ` item under `## Review`; each focus gets its own additional `node-reviewer` told to scrutinise that area.

## Fence syntax

One `- ` list item per path under `## Fence`; the first token is the path, anything after it is a note.

- `path/exact.ts` matches that file.
- `src/auth/` (trailing slash) matches everything below the directory.
- `src/**/*.test.ts` is a bash pattern where `*` also matches `/`.

Fence new files too: a file the plan node creates needs its path in the fence.
Generated files the change produces (lockfiles, snapshots, migrations) belong in the fence of the plan node that produces them.

## Sizing rules

1. **Tracer bullet first.** Prefer a thin vertical slice through every layer that works end to end over a horizontal layer that works only once later plan nodes land.
2. **Contract first.** When several parallel plan nodes consume the same new types, schema or interface, put that contract in its own plan node in an earlier wave; its `Exposes:` line is what the others build against.
3. **One fresh context.** The implementer can hold the plan node, the brief, the dependency contracts and every fenced file at once.
4. **One-pass diff.** The reviewer can judge the diff in one read; the rough bar is under ~400 changed lines, excluding generated code.
5. **Ends green.** After the plan node merges alone, the build and the existing tests pass; every acceptance command passes.
6. **Disjoint fences per wave.** No path matches the fences of two plan nodes in the same wave, so their branches cherry-pick onto the run branch without conflict.

## Acceptance

Each `## Acceptance` item is one checkable statement plus the exact command that proves it, as in the template.
The reviewer runs those commands; an item without a command is judged by reading the diff, so reserve that for statements a diff answers directly ("no new public export in `src/index.ts`").
Commands run from the root of the implementer's own checkout, so write them repo-relative (`python3 -m unittest test_todo.py`, never `cd /abs/path && ...`).
A command is collected by the item's source. A plan node `## Acceptance` item yields a command only through its last ` - ` + backtick separator: the text between that separator and the item's final backtick (the item form `` - [ ] states the outcome - `cmd` ``, where the statement may itself open with a code span); an item with no separator is judged from the diff, whatever its backticks (``` `finish` contains no `reset --hard` ```), as is any item not ending in a backtick. A brief `## Checks` item and a specialist `## Verify` item are always commands: when the item starts and ends with a backtick, the command is the text between its first and last character, inner backticks kept (a double-backtick span `` ``cmd`` `` drops two backticks on each side); otherwise the separator rule applies; an item that is neither wholly backticked nor has a separator is run as written (the whole item text is the command), never skipped.
Every brief `## Checks` and `## Acceptance` command is run again by `scripts/finish` in a fresh clone of the final revision holding only tracked files (no ignored or untracked files) and the local branches of the repo (`main` resolves there), so a command that needs setup includes it (for example `npm ci && npm test`).
Fence paths are repo-relative too; no absolute path appears anywhere in a plan node.

## Review level

Every plan node declares how much review its diff needs in an optional `## Review` section, after `## Acceptance` and before `## Depends on`; a missing section means `standard`.
The first non-blank line outside HTML comments is the level; each `- ` item is a focus.
Levels are ordered `standard < specialist < council` and cumulative.

Pick the level from behavioural risk, not from size:

- `standard`: the acceptance commands catch wrong behaviour. Required checks plus one independent `node-reviewer`; the minimum for every plan node.
- `specialist`: the change touches a risk area (security, data, concurrency, public interface, migrations). Add one `- ` focus item per area, each a short phrase naming what to scrutinise; each focus gets an additional `node-reviewer`. At least one focus is required.
- `council`: a failure would cross plan nodes or ship irreversible or user-visible behaviour. Everything in `specialist`, plus the whole-branch council after all plan nodes merge.

A configured minimum in `.node-loop/policy.md` raises the effective level above the declared one; declare the level the risk calls for, never above it to be safe.
Focus items belong only under `specialist` and `council`; under `standard` they are errors.

## Smells

A plan node with any of these smells gets split, merged or rewritten before the planner yields:

- An acceptance item needs "and" more than twice: it is several plan nodes.
- Its fence overlaps a plan node in the same wave: move the shared path into an earlier contract plan node or serialise the two.
- An acceptance item cannot be checked ("works well", "is clean", "handles errors properly"): rewrite it as an observable outcome with a command.
- It only makes sense together with another plan node (neither can merge alone and stay green): merge them, or cut a contract plan node both depend on.
- Its `Consumes:` names an interface no dependency `Exposes:`: add the dependency or the missing contract plan node.
- An acceptance command or path is absolute or starts with `cd`: rewrite it relative to the repo root, since the implementer runs in its own checkout.
- Its fence has an entry outside its specialist's `## Owns`: split the plan node per specialist, or set `## Specialist` to `none`.
- Its `## Review` level is `specialist` or `council` with no `- ` focus item, or `standard` with focus items: add the focus or raise the level, or drop the focus (`scripts/policy review` rejects the mismatch).
- Its `## Review` level is below the configured minimum (`MIN=` from `scripts/policy review`, from `.node-loop/policy.md`): raise it; the minimum applies anyway, so a lower declaration only misstates the review.
