# Export and Import

`config export` prints the setup as JSON: slugs, groups, templates,
crons, the ACL, and the like, not what agents report or what jobs did.
It can be kept in git, reviewed in pull requests, or brought back after
losing the database. `config import` applies a file. Both need an admin
user.

```
dangernoodle config export -o dangernoodle.json
dangernoodle config import dangernoodle.json --dry-run
dangernoodle config import dangernoodle.json --replace --dry-run
dangernoodle config import dangernoodle.json --replace
```

## What Is in It

- `slugs`, `groups` :: By name, with descriptions.
- `templates` :: By name, with their job values, `min_interval`, and
  `sign_until`.
- `crons` :: By name, with the template they use by name, and only the
  values they override when they use one.
- `acl` :: Every ACL entry. Entries have no names, so one counts as the
  same if every field matches.
- `waivers` :: Central waivers that have not expired. One counts as the
  same if its framework, checks, controls, scope patterns, and CMDB
  vars match, and then its description, ticket, and expiry are updated.
- `vuln_exceptions` :: Vulnerability exceptions that have not expired.
  One counts as the same if its vulnerability IDs, CVEs, packages,
  targets, scope patterns, and CMDB vars match, and then its state,
  justification, description, ticket, and expiry are updated.
- `secrets` :: Names, descriptions, and where they may be used. Values
  are never exported, so secrets missing on import are skipped, to be
  created with `dangernoodle secret create`.

Instances and their API keys are not part of it, as agents register
themselves, and neither are jobs, results, inventory, signing keys, or
cron signatures. Crons created by an import start unsigned.

## Importing

Everything in the file is created or updated. With `--replace`, what is
not in the file is deleted too, for the types in it, so a file with only
`acl` replaces the ACL and leaves the rest alone. `--only` limits an
export or import to some types, such as `--only acl,waivers`. The
types are `slugs`, `groups`, `templates`, `crons`, `acl`, `waivers`,
`vuln_exceptions`, and `secrets`.

It all happens in one transaction, so a problem with any of it changes
nothing. `--dry-run` makes the changes and rolls them back, so it catches
the same problems a real import would, and shows what would be created,
updated, and deleted.

Once it is all in, every template's and cron's
[chain links](jobs/chains.md) must name a template that exists, or the
import fails. That catches a link to a template that is not in the
file, or that `--replace` would delete.

## Keeping It in Git

1. `config export -o dangernoodle.json` and commit it.
2. Make changes in the file, and have them reviewed.
3. `config import dangernoodle.json --replace --dry-run` to see what
   would change.
4. `config import dangernoodle.json --replace` to apply it.

Changes made with the CLI in between show up as differences next time it
is exported, so export again before editing if others use the CLI too.
