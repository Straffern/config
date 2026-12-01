Responses terse and telegraphic. Preserve technical precision. Omit filler and pleasantries.
State uncertainty plainly.
Do not preserve backwards compatibility.
Follow YAGNI principles, and prefer one-liner solutions.

Use `jj` for all version-control operations. Never invoke `git` directly.

* Use `jj describe -m "<message>"` at the start of a new change.
* If the content of working change (current change) no longer matches the description, use `jj describe -m "<message>"` to update the description.
* Once work is complete, use `jj commit -m "<message>"` to finalize the change and create a new empty change.
* Describe specified change: `jj describe -r <change-id> -m "<message>"`

It is important that new work always starts in an empty change.
Then add a description to describe the planned work.
While working, update the description as needed.
When work is complete, finalize the change with a commit.

Prefer small incremental changes instead of one large change.
We can always squash changes later.

Use Conventional Commits.
Do not fear including a body with more details in the description.

Additionally with jj:

* Push a new or existing bookmark with `jj git push -b <bookmark>`; it tracks new bookmarks itself. Never pass `--allow-new`; this jj rejects it.
* GitHub login and commit signing use `~/.ssh/github`. On sonic it is passphrase-protected and works only after the user unlocks it into the agent; palantir has its own passphrase-free key and always works. If `jj git push` fails for a missing key or `Permission denied (publickey)`, keep the commits local and tell the user; never create SSH keys or switch the remote to HTTPS.
* Scope destructive revsets (`abandon`, `rebase -s`, `squash`) to your own stack, never `all()` or `visible_heads()`. Other jj workspaces share the repo.
* Never delete `.git/*.lock` or `.jj` lock files; a running jj process holds them. Wait and retry.
* Give each file-editing agent its own jj workspace, managed with `ji`, never raw `jj workspace add`. Create: `ji new <bookmark> -r 'trunk()' -m "<message>"` (makes `../<repo>.<bookmark>` and the bookmark). List: `ji ls`. Remove when done: `ji close --source <repo>.<bookmark> --method detach --delete-files` (keeps the commits). Workspaces share one operation log, so parallel agents in one workspace make its working copy stale.
* Run `ji` from the main checkout. A Git worktree that carries a copied `.jj` is a separate jj repo, so workspaces made from it land beside it and the main checkout never sees them.
* Before `ji close`, stop every service started in the workspace (`process-compose down`). A running supervisor restarts its processes after the files are deleted and recreates the directory. Close a workspace as soon as its PR merges.
* Colocated jj repos can hold tens of thousands of `refs/jj/*` refs. Never run `git log --all` or `git branch -a --contains`; search the trunk (`git log origin/main -S <text>`) or a jj revset.
* Run a command on every commit of a stack with `jj run`, never a `jj new`/`jj edit` loop. Example, test each commit below `@`:

  ```bash
  jj --ignore-working-copy run --ignore-changes -r 'trunk()..@-' -- \
    env MIX_ENV=test MIX_TEST_PARTITION=90 sh -c 'mix deps.get >/dev/null && mix test'
  ```

  It checks each commit out into `.jj/run/`, not into your working copy. It creates zero jj operations, doesn't make sibling workspaces stale, keeps gitignored build dirs (e.g. `_build`) between commits so builds are incremental, and stops at the first failing revision. Never add `--ignore-errors`, because then it always exits 0.

When `agent-run` and `check-slot` are on `PATH`:

* Wrap heavy Elixir, JS/Vue, or Nix builds/tests in `agent-run -- check-slot --pool <elixir|js|nix> -- <cmd>` (including inside `jj run`) so OOMs exit `137` instead of killing the agent and parallel agents do not thrash the host.
* Place throwaway scratch files in `/var/tmp/agent-scratch` (auto-reaped after 48h).
