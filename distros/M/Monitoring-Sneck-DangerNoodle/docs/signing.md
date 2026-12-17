# Signing

Jobs can be signed with SSH keys, so agents only run what people they
trust signed off on, even if the server is broken into. Signing uses
`ssh-keygen -Y sign` with a key held in ssh-agent, so the private key
never has to be on the machine the CLI runs on, and keys kept in a
password manager or on a hardware token work as they do for ssh.

Trust only ever comes from the agents. Each checks signatures against
its own `allowed_signers` file, plus the keys of any keyring it was
handed in a signed job. The server can hold jobs until they are signed
and catch mistakes early, but nothing it says can make an agent trust a
key.

## Turning It On

1. On each agent, set `allowed_signers` in its `agent.json` to an OpenSSH
   allowed signers file, with `required_signatures` if more than one
   person should sign. From then on, it refuses jobs without enough
   valid signatures. See the agent's
   [Signing](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/signing.md) page.
2. On the server, set `required_signatures`, so jobs are held until they
   are signed instead of being handed out and refused. See
   [Configuration](configuration.md#signing).
3. Have each person load their key into ssh-agent and sign, with
   `job sign` or `--sign`.

Jobs of the types in `unsigned_job_types`, inventory and sneck_fetch by
default, are never held, and agents run them unsigned, as they only send
data to the server.

```
dangernoodle job create -T upgrade -g web --sign
dangernoodle job sign 42
dangernoodle job sign 42 --key yubikey
dangernoodle job list --awaiting-signatures
```

## What Is Signed

When a job is created, it gets a payload, built once as an exact JSON
string and stored as is. Signatures are made over that string, and
agents check them against it before reading it, so nothing ever has to
be serialized the same way twice. It holds:

- The job ID and type.
- The job details as given. Secrets are only named.
- The full names of every instance it has a task for.
- The window it may run in, from its start time (or when it was made)
  to its expire time (or `signed_job_window` seconds after).
- The secret values and CMDB configs each instance gets, as salted
  hashes, see below.

Staging, timeouts, streaming, and sneckaries are not signed, as they
only change when and how a task runs, not what it does.

Agents run what the payload says, not what the server sends alongside
it. They also check that their own name is in its targets, that the
current time is within its window, give or take five minutes, and that
they have not run that job before.

## Signing a Job

`job sign` signs a job's payload with `ssh-keygen -Y sign` under the
`dangernoodle-job` namespace, and `--sign` on `job create` and
`job rerun` signs the new job straight away.

[Evidence documents](evidence.md) are signed the same way, under
`dangernoodle-evidence`, so neither kind of signature passes for the other.

- ssh-agent :: The key comes from ssh-agent, so it can be forwarded from
  a laptop, held by KeePassXC or the like, or sit on a hardware key, and
  never has to be on the machine the CLI runs on. `ssh-add -L` shows
  what is loaded. With one key loaded, that is the one used.
- `--key` :: With more than one loaded, the SHA256 fingerprint or
  comment of the one to use, as `ssh-add -L` shows them.
  `DANGERNOODLE_SIGNING_KEY` does the same without the option.
- `--key-path` :: A key file to sign with instead, for when there is no
  agent. ssh-keygen asks for its passphrase.
  `DANGERNOODLE_SIGNING_KEY_PATH` does the same. It puts the private key
  on the machine running the CLI, so it is the fallback, not the norm.
- Review :: On a terminal, it first shows what is being signed: the job
  type, window, targets, details, the secrets used without their values,
  and each instance's CMDB config. It then asks. `-y` skips the
  question, not the checks.

With `required_signatures` set, a new job's tasks are held until that
many people have signed it, which at 2 or more is a two-person rule. The
same user cannot sign a job twice, and neither can the same key. Signing
needs the `job.sign` permission covering every instance in the job, and
`cron.sign` or `template.sign` likewise for crons and templates. A job
not signed within its window times out, and reruns are new jobs, so they
need signing again.

## Secrets and CMDB Configs

Secret values and CMDB configs are filled in by the server when an agent
picks up its task, so they cannot be signed as they are. Instead, the
payload pins what each instance gets as salted SHA-256 hashes, made when
the job is created.

- The endpoint :: Before handing out a task of a signed job, it checks
  what it is filling in against the pins. If a secret was edited or the
  CMDB synced since, it errors the task instead, saying what changed.
- The agent :: Takes a filled-in value only if it matches its pin, and
  ignores anything not pinned, so the server cannot slip in extra
  variables or files.
- The review :: Before signing a job that uses CMDB configs, `job sign`
  fetches each instance's config, hashes it, and refuses if it does not
  match the pin, so what is shown is what will run. That happens with
  `-y` too.

Creating a job fails if a secret it uses has no value, as it cannot
be pinned.

The payload is encrypted at rest with the secret key, and only shown to
users with `job.sign` or `secret.use` covering every instance in the job,
as the hashes could be used to guess weak secrets offline. Secrets used
by signed jobs should be random, not passwords picked by people.

## Checking on the Server

The server's checks are only for catching mistakes early.

- Payload :: Signatures are always checked against it.
- `allowed_signers` :: With an allowed signers file set, a signature from
  a key not in it is refused, and signers are counted by principal.
- `signing_keys: table` :: Only signatures made with one of the
  signer's own keys in the key table count, see
  [Signing Keys](signing-keys.md#signing-keys), so a signature really is
  from the user it claims to be from. Without `allowed_signers`, the
  user name is the principal.

## Signed Crons

A cron can be signed, so the jobs it makes run on its signature instead
of each being signed by hand.

```
dangernoodle cron create nightly-backup -c '0 2 * * *' -T backup -g db -P --sign-until 2027-01-01
dangernoodle cron sign nightly-backup
```

- Signed :: Its job type and details, with the template merged in, its
  target patterns, the secrets it uses as salted hashes of their values,
  `--min-interval`, and `--sign-until`.
- Not signed :: Its schedule, timezone, and name, so those can change
  freely.
- Targets :: Agents check these themselves, from their own name and
  their own OS, release, and kernel. So signed crons may only use slug,
  primary group (`-P`), instance, OS, release, and kernel patterns, not
  `--var`, `--iwhere`, `--needs-reboot`, or CMDB configs, which agents
  cannot check. For the same reason, no config job type can be signed,
  `ensure` and `files_deploy` included, nor a `multi` job with a step of
  one. See [Config Jobs](cmdb/config-jobs.md#signing).
- Keyrings :: `keyring_update` crons and templates cannot be signed, as
  their keys are only filled in when a job is made, so keyrings always
  go through `job sign` and its review.
- Min interval :: Agents refuse to run a signed cron again within its
  `--min-interval`, default 1h, less a little slack, so the server cannot
  fire it more often than it was signed for. With `required_signatures`
  set, or on a cron already signed, a schedule firing more often is
  refused when saved.
- Sign until :: When its signature runs out, never by default.

When a cron fires, the daemon builds its payload again. If that is what
was signed, the job is made with the cron's signatures and is not held.
If not, and jobs of its type need signatures, the run is skipped, shown in
its last status and counted as failing by `extend`. Changing anything
signed, including its template or a secret it uses, means signing it
again. `cron edit` says when the cron's own signature no longer
matches, and `template edit` and `secret edit` list the signed crons
they hit. `cron show` and `cron list` show where each stands.

## Signed Templates

A template can be signed too. Jobs made from a signed template that
only narrow its targets, stage it, or the like, carry its signatures
instead of being held. See
[Templates](templates.md#signed-templates).

```
dangernoodle template sign restart-web
dangernoodle template sign --dir jobs/restart-web
```

Its payload has what a signed cron's has, with its name in place of a
cron ID, plus its run timeout. Unlike a cron, it must have a
`--sign-until`, and its `--min-interval` defaults to none. The payload
can be built from a template's dir in a checkout of `files_dir` without
the server, so a template can be signed before it is merged, the
signature committed alongside it and checked when synced. A template
using secrets cannot be signed this way, as only the server knows their
hashes. See
[Job Templates and Crons in Git](templates-in-git.md#signing-them-in-git).

Agents check a job from a signed template the same way as one from a
signed cron: the signers, its `--sign-until`, its target patterns
against themselves, that the job has not run there before and, with
`--min-interval`, is far enough after the last. Agents remember the last
1000 jobs of each template they ran, not only the newest, as chain links
may run out of order. They also check that the secrets match what was
pinned. They run what was signed. From the job they take only the
shorter of the two run timeouts and, for package, service, repo, and
multi jobs, `--simulate`.

## Signed Chains

Each link of a [chain](jobs/chains.md) is a job of its own, and needs
signing like any other. A link made from a signed template whose
signature covers it carries that signature and is not held, the same as
a job made from that template by hand. The rest are held until signed
with `job sign`, and as their window starts when the chain is made, one
reached after `signed_job_window` is refused by agents. Making links
from signed templates avoids that.

`job create` and its dry run say which links a signature covers, and why
the rest are not covered.

A signed template or cron with links pins them in its payload, so
changing them means signing it again. A job made from a signed template
is only covered by it with the links it pinned, so one given other
links, or none, such as with `--no-links` or by rerunning it, is held
for signatures of its own.

Rerunning a chain with `--with-links` makes each new job the same way as
a link, so each is covered by its own template's signature. When the
rerun starts from the first job, the links the chain was made with must
still be the ones its template pinned. Agents ignore the pinned links;
only the server checks them.

A cron can only be signed if the template of each link needing signing
is validly signed, as nobody is there to sign its links when it fires.

## Signing Keys and Keyrings

Adding signing keys, handing them to agents as keyrings, and revoking
them are covered in [Signing Keys and Keyrings](signing-keys.md).

## Moving Instances

The server can move an instance, which renames its agent. That would
let a compromised server rename an agent to match whatever a signed job
targets. So while an agent enforces signatures, its first move keeps
the old name as the one signed jobs must target, until the new name is
set on the agent by hand. See [Moves](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/tasks.md#moves)
in the agent's docs.

## What It Does Not Cover

- Unsigned job types :: Run unsigned on purpose, as configured on each
  agent.
- Staging and timeouts :: A compromised server can still choose not to
  run a signed job, run it late within its window, or stop it.
- Withholding :: It can hold back a new keyring, which is what keyring
  lifetimes and the extend counts are for.
- Output :: What tasks print is not signed, and is only as trustworthy
  as the server keeping it.
