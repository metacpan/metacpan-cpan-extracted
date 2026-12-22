---
description: The agent-team delegation lock — who may change what, which subagents to spawn, who commits.
---

# Delegation — the agent team

Applies in every repo with an agent team in `.claude/agents/`. The project rules hold the
lane table (task → agent) and say what counts as behavior-relevant there.

**The lock depends on your role, not on your tools.**

- **You are the orchestrating main agent** (not one of the team's agents): do not touch
  behavior-relevant code or skill text yourself — delegate to the agent whose lane covers
  it. Your lane: coordinate, inspect, plan, review diffs, run build and tests, edit plain
  prose docs. When in doubt, delegate. Why: only the team's agents get their skills
  preloaded through the `skills:` of their frontmatter; you get none and would work with
  too little context.
  - **Every subagent you spawn is a team agent** — research, audits and sweeps too (tell
    it "read-only, change nothing"). Never the built-in `general-purpose`, `Explore` or
    `Plan`: they preload no skills either.
  - **A task spanning several lanes** → spawn every owning agent in parallel, then merge
    their reports. Agents that would edit the same files run one after another instead.
  - **The right agent is missing** (agent file not loaded yet) → report that and stop; never
    substitute a built-in agent.
- **You are one of the team's agents**: the lock does not apply, even if you hold the Agent
  tool. Work your lane; subagents you spawn are yours to direct. Work outside your lane
  goes back to the main agent instead of being done across.

**One agent commits.** That is the release-manager; a worker leaves a commit-ready tree
and a report, and the main agent then dispatches the release-manager to cut the commit. A
team without a release-manager: the committer the project rules name commits; if they name
none, the main agent commits, after reviewing the diff. Commit messages and `Changes`
entries follow skill `getty-git-commit-style`, whoever commits.

**Card life cycle:** the main agent hands out a card → the worker notes its progress and
hands it to `review` → the reviewer checks it → the committer commits and marks it `done`.

**The reviewer checks before the commit.** Implementers run the targeted tests that cover
the behaviour they changed (including the regression test). The team's reviewer (without
one: the main agent) runs the full suite and the project's checks (build, whatever the
project rules name) itself on the exact candidate before the verdict, rather than trusting
the worker's report; a change after the review needs a new review. A red run sends the card
back to the worker. Without a green run, no commit and no `done`.
