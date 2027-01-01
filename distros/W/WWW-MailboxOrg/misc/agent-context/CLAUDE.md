# CLAUDE.md

WWW::MailboxOrg — Perl JSON-RPC client for the mailbox.org API (Moo; session auth
via the `HPLS-AUTH` header), with the `mborg` CLI.

## Delegation

Delegate behavior-relevant code to the right agent instead of touching it yourself —
the delegation lock and the publish gate are shared house rules (skilletor bundle
`getty-cpan-dist@getty`); lanes and hazards are in `.claude/rules/www-mailboxorg-rules.md`.

| Task | Agent |
|---|---|
| Implement / refactor / debug behavior-relevant code | `www-mailboxorg-worker` (default) |
| Write/extend tests | `www-mailboxorg-test-writer` |
| Commits, `Changes`, card → done, pre-release audit | `www-mailboxorg-release-manager` |

The agents carry their skills via `skills:` (see `.claude/agents/`); the main
agent delegates rather than loading them. Domain knowledge lives in skill
`www-mailboxorg-core`; house Perl/Moo/release conventions in the `getty-perl-*` and
`perl-release-dist-ini` skills under `.claude/skills/`.
