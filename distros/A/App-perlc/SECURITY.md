# Security policy

Report a vulnerability privately at
<https://github.com/tmhall/perlc/security/advisories/new>, which needs a GitHub
account. Please don't open a public issue for it.

Only the latest release on CPAN gets security fixes.

perlc runs code from the repository it checks: `perl -c` runs `BEGIN` blocks and
`use` statements, and a saved `.perlcrc` can run setup commands. That is
expected, not a vulnerability, so don't run perlc on code you don't trust.

I maintain this alone, in my spare time, so I can't promise how soon I'll
answer.

Last updated 2026-12-24.
