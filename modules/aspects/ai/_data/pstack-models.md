---
description: pstack per-role model choices in omp (overrides ~/.agents/pstack-models.md)
alwaysApply: true
---
# pstack model configuration for omp. It overrides ~/.agents/pstack-models.md, which belongs to other harnesses: never read it for model choices or write it from omp.
# Each value is an omp model role. Pass it verbatim as the subagent `model` (e.g. `model: "@slow"`); omp-role-routing resolves it.
# /setup-pstack in omp: the models behind these roles are chosen in /model → Roles. Change a role there, not here.
# defaults: 3
feature, refactoring: @task
bug-fix: @task
perf-issue: @task
hillclimb: @task
judgment and prose: @slow
arena runners: @slow, @pstack_panel_b, @pstack_panel_c
arena cross-judge pool: @advisor, @pstack_panel_b
swarm workers: @default
interrogate reviewers: @slow, @pstack_panel_b, @pstack_panel_c
