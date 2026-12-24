---
description: Git in a working tree several agents share — the commands that destroy another agent's uncommitted work, and what to use instead.
---

# Git in a shared working tree

Workers, test-writers, the reviewer and the main agent usually share one working tree.
**Assume another agent has uncommitted work in it right now**, also in the files you edit.
Uncommitted work has no backup, and `git status` does not tell you whose changes are whose.

**Never, in any role** — examples; equivalents count too (other flags, aliases, scripts):

- `git stash` in any form, `--autostash`
- `git reset` in every form, plain and `git reset <path>` too: it unstages others' work
- `git checkout -- <path>`, `git checkout <commit> -- <path>`, `git checkout -f`/`-B`,
  `git restore`, `git clean`
- switching the branch or moving HEAD: `git checkout <branch|commit>`, `git switch` (also
  `--discard-changes`), `git pull`, `git rebase`, `git bisect`, `git commit --amend`,
  `git cherry-pick`, `git merge`
- deleting or overwriting files outside your task: `rm`, `git rm`, `>` redirection,
  generators, whole-tree formatters. Scoped edits of your own files are fine.

Not for a clean test baseline, not "just for a second", not because the tree looks like
yours alone. Read-only commands are always fine: `status`, `diff`, `show`, `log`, `blame`,
`stash list`, `clean -n`.

**The one exception** is the committing role named by rule `agent-delegation` (its fallback
included): it commits, and it lands work per skill `getty-git-usage` (rebase, merge,
cherry-pick, `pull --ff-only`) — only after the main agent has stopped every other writer
(no worker or test-writer running).

**Stage by name.** Never `git add -A`, `git add .`, `git add -u` or `git commit -a`. Stage
the files of the change by path; before the commit, read the whole `git diff --cached`,
including entries you did not stage.

**Undo only your own edits, by editing them back** — you know what you changed. Never
rebuild a whole file from `git show HEAD:<path>` when others may have edited it; `git diff`
shows their changes too. Unsure what is yours: ask the main agent.

**Foreign changes in a file you must touch:** leave them, work around them, name them in
your report. Never revert them, even when they break your build.

**Need isolation** (experiment, bisect, other branch, clean baseline): a separate worktree
outside the tree (`git worktree add --detach <dir> <commit>`), or ask the main agent.
Remove only your own clean worktree, without `--force`. Never remove other worktrees, never
`git worktree prune`, never `git gc --prune=now`.
