# Merge and clean

`<run>` is the run id, `<dir>` the run directory (`.swarm/runs/<run>` under
the repository root), `<base_sha>` the run's base commit.

## Merge

Everything is merged into `swarm/<run>/merged`, in its own worktree, never
into the user's branch.

1. **Merge worktree**, once:
   `git worktree add -b swarm/<run>/merged "<dir>/wt/merged" <base_sha>`.
   If the branch already exists (an earlier, interrupted merge), use
   `git worktree add "<dir>/wt/merged" swarm/<run>/merged` instead, and skip
   the lanes `run.json` already lists under `merged`.
2. **Every lane, in order**: skip a lane whose branch has no commits
   (`git rev-list --count <base_sha>..<branch>` is `0`) and say so. Merge the
   others one at a time:
   `git -C "<dir>/wt/merged" merge --no-ff -m "swarm <run>: merge session <k>" <branch>`.
   Add k to `merged` in `run.json` after each one.
3. **On a conflict**, the merge stops. `git -C "<dir>/wt/merged" diff
   --name-only --diff-filter=U` lists the files. Resolve each one in the
   merge worktree, guided by the plan's contracts and both lanes' tasks,
   `git add` it, then `git -C "<dir>/wt/merged" commit --no-edit`, and go on
   with the next lane. If a conflict cannot be resolved cleanly, stop and
   tell the user which lanes and files collide.
4. **Check**: run the checks from `plan.md` inside `<dir>/wt/merged`, and
   summarize the merge with `git -C "<dir>/wt/merged" diff --shortstat
   <base_sha>`.

Merging `swarm/<run>/merged` into the user's own branch happens only on the
user's clear yes, as a normal `git merge` in their working tree.

## Clean

Only when the user wants it. First make sure no lane is still running.

- **Worktrees** (keeps branches and files): `git worktree remove --force
  "<path>"` for every worktree under `<dir>/wt/`, then `git worktree prune`.
  Desktop sessions' worktrees are not under `<dir>`: they belong to the app
  (see [desktop engine](desktop-engine.md)).
- **Branches** (ask first: loses work): `git branch -D` for each of
  `git for-each-ref --format='%(refname:short)' refs/heads/swarm/<run>/`.
- **The run's files** (ask first: loses the plan, the reports and the
  logs): delete `<dir>`.
