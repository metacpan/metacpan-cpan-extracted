---
description: The publish gate — nothing leaves the machine or speaks in the maintainer's name without an explicit go-ahead; the team's board is exempt.
---

# Publish gate — never without permission

Local work — build, test, commit — is fine anytime. Everything that leaves this machine or
speaks in the maintainer's name waits for the maintainer's explicit go-ahead, even when a
plan, ticket or status document lists it as the next step:

- releases and uploads — CPAN, npm, any package registry or store, `gh release`
- pushing commits or tags, publishing images, deploying, changing a repository's visibility
- any write on a public tracker — issues, pull requests, comments, reviews

A go-ahead covers what it names. It may be standing — given once for a named scope, such as
a hub pushing its own repo, and recorded in the project's `CLAUDE.md` or memory; it covers
that scope and nothing beside it. Heading toward anything else on the list: stop and ask.

**An approved release is pushed straight to its release branch** (`main` unless the project
rules name another), with its tag, unless the project rules route it through a pull request.
Where the owner has allowed that push past a host rule, a notice that the rule ("changes must
be made through a pull request") was bypassed is expected, not a reason to stop or open one.
A push the host rejects outright is reported, never forced.

**Whether a push to `main` reaches plugin users depends on the catalog entry.** One pinned
to a tag (`ref`) moves only when that `ref` moves — itself a push behind this gate. One
without a tag follows `main`, and a push there reaches users as their hosts pick it up
(version, update settings and a reload decide when; skill `claude-code-plugin-engineering`).
Either way the push waits for the go-ahead.

**The team's board is not behind this gate.** Writing cards and syncing the board to its
remote is how agents hand work to each other, and it is durably authorized: never ask
first, never hold it back. A "don't push" in a plan or brief means commits and tags, not
the board.

**Public trackers are not a queue.** The team's board is the agents' working surface,
churned freely. Public issues and pull requests (GitHub, Codeberg, CPAN RT, …) carry real
people's reports under the maintainer's name: never list, read, comment on, close or create
one on your own initiative — only when the user names the specific issue or pull request to
handle.
