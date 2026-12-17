# Signing

Without signing, the agent runs whatever the server tells it to, within
`job_types`. With it, the agent only runs jobs signed by enough of the
SSH keys it trusts, so a compromised server cannot run commands of its
own, change what a job runs, or hand out other secrets.

People sign jobs on the server side with `ssh-keygen -Y sign`, which
works with ssh-agent and hardware keys. See the server's
[Signing](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/signing.md)
for that side.

It needs `ssh-keygen` from OpenSSH 8.2 or newer.

## Turning It On

Point `allowed_signers` in `agent.json` at an OpenSSH allowed signers
file, with the agent stopped.

```
{
   ...
   "allowed_signers" : "/usr/local/etc/dangernoodle/allowed_signers",
   "required_signatures" : 2
}
```

The file is the usual format read by `ssh-keygen -Y verify`. Limiting
keys to the `dangernoodle-job` namespace keeps them from vouching for
anything else, and `valid-before` makes a key stop counting at that
time, such as for a contractor.

```
jdoe namespaces="dangernoodle-job" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... jdoe@laptop
asmith namespaces="dangernoodle-job",valid-before="20270101" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... asmith@desk
```

Keep it somewhere only root can write. Trust only ever comes from this
file and installed keyrings, never from the server, so adding or
revoking a key in the file means editing it on the agents, by hand or
with config management.

- `required_signatures` :: How many different principals must have
  signed a job, default 1. 2 gives a two-person rule. A principal counts
  once however many of its keys signed.
- `unsigned_job_types` :: Job types run without a signature, default
  inventory and sneck_fetch, which only send data to the server, and
  cmdb_push, which only keeps the CMDB config for reading.
  `keyring_update` may not be in it.

## What Is Checked

A task of a job type not in `unsigned_job_types` only runs if...

- It has a payload of a known version for its job.
- Enough different principals in the allowed signers file, or an
  installed keyring, signed it.
- This agent's name is in its targets.
- The current time is within its window, give or take five minutes.
- It has not run here before. Job IDs are kept in `signed_jobs.json`
  until their window ends, so a job cannot be replayed.
- What the server filled in matches what the payload pinned.

Anything else is refused as errored, with the reason in its stderr. A
signed task runs the job type and details it was signed with, not what
the server sends beside them.

### Pinned Values

Secret values and CMDB configs are filled in by the server per target,
after signing, so the payload pins them as salted SHA-256 hashes made
when the job was created. Each value the server sends must match its
hash, and anything not pinned is ignored. A secret or config changed
since the job was signed is refused rather than run.

### Moves

The server can move an instance, which renames the agent. As that would
let it rename the agent to whatever a signed job targets, the first move
while `allowed_signers` is set keeps the old name as `signing_name`, and
signed jobs must keep targeting that. After a move made on purpose,
set `signing_name` to the new name, or remove it, while the agent is
stopped.

## Signed Crons

A job a signed cron made comes with the cron's payload and signatures,
and runs on those without the job itself being signed. The cron's
signatures are counted the same way, and then the agent checks...

- It matches the cron's target patterns itself: its slug, primary
  group, and instance from its name, or `signing_name`, and its OS, OS
  release, and kernel, found the same way as for the inventory.
- The cron's signature has not run out, if it was given one.
- It is not a `keyring_update`, which a cron cannot sign.
- The job is newer than the last one the cron ran here, and that was at
  least `min_interval` ago, less a grace of five minutes or a tenth of
  the interval, whichever is smaller. The server cannot run it more
  often than signed.
- The secrets it fills in match what the cron pinned.

It runs the job type and details the cron was signed with. When each
cron last ran here is kept in `cron_runs.json`. A job from a cron that
fails these may still run if the job was signed by hand.

## Signed Templates

A job made from a signed template comes with the template's payload
and signatures, and runs on those, so people allowed to create the job
can run a reviewed signed template without signing it again. The
checks are those for crons above, except...

- The template's signature always has a `not_after`, its `sign_until`.
- `min_interval` is only checked if it is not 0. A job is never run
  twice, going by the last 1000 jobs of the template run here, not by
  being newer than the last, as chain links are made before they are
  released, so may run out of order. One older than all 1000 is
  refused.
- `keyring_update`, `package_config`, `files_deploy`, `repo_config`,
  `ensure`, and every config unit's job type, such as `kernel_config`,
  see [Config Units](config-units.md), are refused, since their configs
  are filled in at pickup. So are `multi` jobs with such a step.

It runs the job type and details the template was signed with. The only
thing taken from the job is `dry_run`, for package, service, repo, and
multi jobs, as a dry run does less than what was signed. A multi job
makes every step a dry run. The run timeout is the shorter of the job's
and the signed one. When each template last ran here is kept in
`template_runs.json`. A job that fails these may still run if it was
signed by hand.

## Keyrings

Editing `allowed_signers` on every agent gets old. A `keyring_update`
job hands the agent the signing keys from the server's key table
instead. Its job is signed and checked like any other, so the people
who may already sign jobs decide which keys get added.

- Once installed, the keys count alongside those in `allowed_signers`,
  each under its user name, with its `valid_before` if it has one.
- The job ID is the keyring's serial. A keyring is only taken if it is
  newer than the one installed, so the server cannot hand out an old one
  again.
- If the job gave a `not_after`, the keyring's keys stop counting then.
- Keyrings are only taken with `allowed_signers` set, as that is where
  trust starts.
- Each keyring replaces the last, so a key left out of a new one is
  revoked once it is installed.

The keyring is kept in `keyring.json`. The agent sends which job it
came from and when it runs out with each poll, so the server can show
agents that are behind, and `status` shows it too.

A good start is an `allowed_signers` with a few long-lived keys of
people who can sign keyrings, and everyone else coming from the keyring.
