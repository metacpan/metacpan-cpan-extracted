# Job Templates and Crons in Git

Job templates and crons can live in `files_dir` too, one dir per
template or cron under `jobs` and `crons`, named after it, so they
are reviewed in git along with everything else.

```
files_dir/
  jobs/deploy-web/job.yaml
  jobs/deploy-web/deploy.sh
  jobs/deploy-web/app.conf
  jobs/deploy-web/job.yaml.jdoe.sig
  crons/nightly-deploy/cron.yaml
```

`job.yaml` holds a template in YAML, a mapping with the same keys as one
in a `config export`, plus `sign_until` and `min_interval` for signing it,
and three keys naming files in its dir, which are read in when synced.

- `script_file` :: The script, for script jobs.
- `yaml_file` :: The playbook, for ansible jobs.
- `files` :: Extra files, by name.

```yaml
job_type: script
description: deploys the site
group_targets: [ web ]
group_targets_primary_only: true
run_timeout: 600
sign_until: "2027-06-30"
script_file: deploy.sh
files: [ app.conf ]
job_details:
  env:
    DEPLOY_ENV: prod
```

A `multi` template's steps go in a `steps` list under `job_details`, each
of which may name its own `script_file`, `yaml_file`, and `files`. See
[Multi Jobs](jobs/multi.md).

A confirm window goes in `job_details` too, as `confirm`,
`confirm_paths`, and a `confirm_notify` mapping. See
[Confirm or Roll Back](jobs.md#confirm-or-roll-back).

Chain links go in a `links` list, each with `template` and
optionally `when`, `after_reboot`, `reboot_timeout`, `delay`, `barrier`,
`require`, `only_succeeded`, and `delegate`. Times are in seconds. A
template they name may be synced in the same run, but a template whose
link names one that will not exist once synced is left as it was, listed
with the reason. See [Job Chains](jobs/chains.md).

`cron.yaml` holds a cron the same way, with the keys of a cron in a
`config export`, its template named by `template`, plus the same three
file keys, read from its own dir.

```yaml
template: deploy-web
schedule: "0 2 * * *"
timezone: America/Chicago
```

The file is the whole definition, so a key left out takes its default,
not what it had before. Files in the dir that are not named are
ignored, and symlinks and anything over 1 MiB are refused. Booleans are
`true` and `false`. A key given with no value, such as `files:` with
nothing after it, is an error, as are a key given twice, aliases to a
mapping or list, and more than one document.

Quote a value that starts with `*`, `&`, `!`, `@`, `%`, `[`, or `{`, or
that has `: ` or ` #` in it, as YAML reads those as syntax. Most are
errors, such as `schedule: */5 * * * *`, but some quietly change the
value. ` #` starts a comment, so `run: grep -c ' #' log` loses the rest
of the line, and a leading `!` or `&` is taken as a tag or anchor and
dropped, so `run: !sudo reboot` is just `reboot`. Quoted, these are
`schedule: "*/5 * * * *"` and `run: "grep -c ' #' log"`.

Syncing, by `files sync` or along with the CMDB, creates, updates, and
removes the templates and crons that came from `files_dir`, shown as
`repo` in `template list`, and never those made with the CLI. A repo
template or cron with the same name as one made with the CLI is an error
and left alone, as is an invalid one. One whose dir went away is
removed, unless crons still use it or chain links name it. `files sync`
lists them as `jobs/NAME` and `crons/NAME`.

A repo template or cron changed with the CLI is put back by the next
sync, listed as `overwritten`. With `files_dir_lock` set in the config,
the CLI refuses to change or delete them at all.

## Signing Them in Git

A template can be signed before it is merged, so the signature is
reviewed and committed with it, and it is a signed template once
synced. See [Templates](templates.md#signed-templates).

```
dangernoodle template sign --dir jobs/deploy-web
git add jobs/deploy-web/job.yaml.jdoe.sig
```

That builds the template from the dir locally, bundled files included,
the same way the server will, signs it, and writes `job.yaml.USER.sig`,
one file per signer so signers never conflict. USER is the user running
it, unless `--user` is given. When synced, each is checked:

- It verifies for the template as synced, so a change to any file in the
  dir after it was signed invalidates the signature, needing signing
  again.
- Its key is USER's, by the key table with `signing_keys: table`, or
  by `allowed_signers`. One of those is needed to tie it to USER.
- USER has `template.sign` covering every instance the template
  targets, by the ACL, with the groups NSS gives USER.

Those that pass count the same as signing with `template sign`. Those
that do not are listed as `signature error`, saying why. A template
using secrets cannot be signed from a dir, as only the server knows
their hashes, so sign it with `template sign NAME` once synced.
