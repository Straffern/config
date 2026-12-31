---
name: pstack-autolith
description: Map pstack (poteto-mode) harness terms to Autolith tools and commands. Load with poteto-mode for non-trivial work in Autolith.
---

# pstack in Autolith

poteto-mode names Cursor and Claude Code tools. Read them as these Autolith equivalents.

## Skills

`skill.load` is a round-trip barrier: issue one per response, as the last call; calls after it in the same response are rejected. Load principle skills one at a time.

## Subagents

- `Task` or subagent: `child.spawn` (`name`, `task`, `context`, `isolation`). Give children that write files their own `isolation` worktree.
- Read-only fan-out over many items: `rlm.map` with a JSON contract.
- `poteto-agent`: a child whose task starts with "Read ~/.agents/skills/poteto-mode/worker.md before anything else." Autolith adds worker.md to child requests anyway; the line keeps the brief self-contained.
- Model settings: read `~/.config/autolith/pstack-models.md`. `child.spawn` starts on the parent's model; set the role's model and effort with `child.update` (`model`, `effort`) while the child is idle, before its real work. `rlm.*` calls take `model` and `effort` directly.
- Finished children: `child.remove`. Background jobs: `job.list`, `job.get`, `job.cancel`.

## Harness terms

- todolist: `plan.update`. Keep it current during multi-step work.
- `/loop` or waiting: async jobs, whose completion wakes you, or `mission-schedule.add` inside a mission. Never sleep loops.
- `AskQuestion`: none. Decide, state the choice, and report it.
- Transcripts: `channel:current` history and `~/.local/share/autolith/conversations/<id>/`.
- Skill folders: shared skills live in `~/.agents/skills/`. Autolith-only skills go in `~/.config/autolith/skills/`.

## Durable state

- Work that spans turns, blockers and decisions: one agenda item each; read `agenda:current` first.
- Typed facts and rules with sources: `fact:relevant` and `rule-define`. Check `fact:predicates`, `fact:rules`, `fact:contracts` and `fact:diagnoses` before defining new vocabulary.
- Reusable workflows: find procedures with `learn` (namespace `procedure`) and run one through `use` as `procedure.<id>`. Annealing turns repeated experience into procedures and rules, so record attempts and outcomes concretely instead of writing pstack-specific memory.

## Missions

Only the user starts a mission. For long, multi-turn or unattended work (Autonomous run, Autopilot, Babysit, Shipping, Multi-phase plan), print a ready form built from the repo's own checks and ask the user to run it, then `(mission :run)`:

```lisp
(mission :start
 '(:objective "..."
   :turn-limit 40 :token-limit 1000000 :wall-seconds 7200
   :criteria ((:id "checks" :description "The targeted checks pass" :gates ("checks"))
              (:id "review" :description "The user accepts the result"))
   :gates ((:id "checks" :kind :command :command "..." :timeout-seconds 600))))
```

While a mission runs: `mission.status` to orient, `mission-schedule.add` for periodic checks, `mission-review.configure` and `mission-review.trigger` for independent review, `mission.verify` to finish, `mission.stop` with evidence when blocked or failed, `mission.invalidate` when external state makes a passed gate stale.
