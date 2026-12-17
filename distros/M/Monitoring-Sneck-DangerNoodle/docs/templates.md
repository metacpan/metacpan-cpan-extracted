# Templates

A template is a named set of job defaults, holding anything a job can
have except start and expire times and `--include-paused`. A job or cron
made from one starts from its values, with anything it sets itself
winning.

```
dangernoodle template create web-uptime -t shell -r uptime -g web --run-timeout 60
dangernoodle job create -T web-uptime
dangernoodle job create -T web-uptime -i web-01 -e DEBUG=1
dangernoodle cron create hourly-uptime -T web-uptime -c '@hourly'
dangernoodle template show web-uptime
```

## Merging

- Targets :: Giving `-s`, `-g`, `-i`, `-O`, `-R`, `-K`, `--var`, or
  `--iwhere` replaces that whole list from the template, and `-s ''` or
  `--var ''` clears it.
- Links :: Giving `--link` replaces the template's chain links, and
  `--no-links` clears them. See [Job Chains](jobs/chains.md).
- Flags :: `-P`, `--needs-reboot`, `--stream`, `--skip-offline`,
  `--cmdb-env`, and `--allow-missing-cmdb` override the template's
  setting, and each has a `--no-` form, such as `--no-stream`, to turn
  off one the template sets.
- Details :: `-e`, `-f`, `--secret-env`, and `--secret-file` add to the
  template's environment variables and files, replacing any of the same
  name. Every other detail given replaces the template's, such as `-r`,
  `--yaml`, `--script`, `-v`, `--action`, `--package`, and `--service`.
  `--jail-package`, `--jail-service`, and `--machine-service` replace
  all of the template's jails or machines. `--full`, `--allow-full`,
  `--update-db`, `--include-phased`, `--simulate`, and `--force` can
  only be turned on, not off, so leave them out of a template whose jobs
  may need to run without them.
- Job type :: Always comes from the template. `-t` may be left out, and
  must match if given.
- Name :: A job's name defaults to the template's.

Jobs record the template they came from in `template_id`, filterable via
`job list -T`.

## Crons

Crons use their template live, so a change to it applies to the next run
of every cron using it. Only what the cron overrides is saved with the
cron. Because of that:

- A template edit that would break a cron using it is refused, such as
  clearing the targets of one that has none of its own.
- Deleting a template crons still use is refused.
- Editing a template needs the `job.create` permission for its job type,
  covering every instance the crons using it would target.
- A template edit changing what a signed cron runs means signing that
  cron again, and the edit lists which.

## Managing Templates

```
dangernoodle template list
dangernoodle template show web-uptime
dangernoodle template edit web-uptime --run-timeout 120
dangernoodle template edit web-uptime -n uptime-web
dangernoodle template history web-uptime
dangernoodle template delete web-uptime
```

Using a template for a job or cron needs nothing beyond what the job or
cron would need without it. A template a chain link names cannot be
renamed or deleted.

## Signed Templates

A job made from a signed template that changes nothing it signed
carries the template's signatures, so it is not held, and agents check
them as they do a signed cron's. Two people can approve a signed
template once, and anyone allowed to create the job can then run it,
such as at 3am, without finding a second signer.

```
dangernoodle template create restart-web -t shell -r 'service nginx restart' -g web -P \
    --run-timeout 120 --sign-until 2027-06-30
dangernoodle template sign restart-web
dangernoodle job create -T restart-web -i web-01
```

- Signed :: Its job type and details, its target patterns, its run
  timeout, `--min-interval`, `--sign-until`, which is required, the
  secrets it uses as salted hashes of their values, and its chain
  links, if any.
- Allowed changes :: A job from it may narrow its targets, by any of the
  instance options, within those signed. It may also set its own name,
  description, note, ticket, stages, streaming, skip-offline, and pickup
  timeout, and shorten its run timeout. Package, service, repo, and
  multi jobs may also add `--simulate`, as a dry run does less than what
  was signed.
- Anything else :: Other details, environment variables, files, CMDB
  configs, a longer run timeout, or chain links other than those it
  signed, `--link` or `--no-links` included, make it an ordinary job,
  held for signatures of its own. `job create` says whether the
  template's signature covers it, and if not, why.
- Min interval :: Agents refuse to run it again within `--min-interval`
  of the last run, if one is set. 0, the default, is no limit, but a job
  is never run twice.
- What cannot be signed :: The same as for signed crons: no CMDB var or
  `--iwhere` targets, `--needs-reboot`, CMDB configs, or secondary
  groups, no `keyring_update`, and no config job type, `ensure` and
  `files_deploy` included, nor a `multi` job with a step of one. See
  [Config Jobs](cmdb/config-jobs.md#signing).

Changing anything signed, by `template edit` or a sync, means signing it
again. `template show` and `template list` show where each stands.
Signing needs `template.sign` covering every instance the template
targets. See [Signing](signing.md#signed-templates).

## From the Files Dir

Templates can live in `files_dir/jobs`, synced and reviewed in git, and
signed there before they are merged, with `template sign --dir`. See
[Job Templates and Crons in Git](templates-in-git.md).
