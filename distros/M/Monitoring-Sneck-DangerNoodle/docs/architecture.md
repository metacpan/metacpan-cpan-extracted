# Architecture

How the pieces of DangerNoodle fit together, what each one talks to, and
what passes between them, down to the signed JSON handed to agents.

## The Pieces

```
  people                          the server host(s)                    each machine
 ┌────────────┐  Unix socket  ┌──────────────────────┐
 │ dangernoodle├─────────────>│ management daemon    │
 │ (CLI)      │  JSON, peer   │ dangernoodle daemon  ├───┐
 └────────────┘  credentials  └──────────────────────┘   │
                                                          ├── PostgreSQL
                              ┌──────────────────────┐   │   base_dir
                              │ endpoint             ├───┘   secret_key_file
                              │ mojo_dangernoodle    │
                              └──────────▲───────────┘
                                         │ HTTPS, agent initiated   ┌───────────────────┐
                                         └──────────────────────────┤ agent_dangernoodle│
                                                                    └───────────────────┘
```

- Management daemon :: `dangernoodle daemon`. Holds all the logic for
  managing things: jobs, crons, templates, secrets, the CMDB, the ACL,
  and so on. It migrates the database on start, sweeps timeouts and
  expired waivers every `sweep_interval`, fires crons each minute, and
  prunes daily. Only one should run.
- CLI :: `dangernoodle`. Never touches the database. Every command is a
  call to the daemon over its socket. Signing happens here, on the
  machine of the person signing, as that is where their key is.
- Endpoint :: `mojo_dangernoodle`, a Mojolicious app. The only thing
  agents talk to. It hands out tasks, fills in secrets and CMDB configs
  at pickup, and takes results, inventory, and sneck reports. Several
  may run against one database. See [Endpoint](endpoint.md).
- Agent :: `agent_dangernoodle`, from the separate
  [agent dist](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent).
  Polls the endpoint, runs what it is handed, and reports back. With
  signing on, it decides for itself what it trusts.
- PostgreSQL :: Everything the server knows, with a history table for
  most of it. See [Audit and History](audit-and-history.md).
- `base_dir` :: Task output, kept on disk rather than in the database.
  Shared by the daemon and every endpoint.
- `secret_key_file` :: The AES-256-GCM key that secret values and
  signing payloads are encrypted with. The daemon makes it, and the
  endpoint needs to read it.

## How They Talk

### CLI to Daemon

The CLI connects to the daemon's Unix socket,
`/var/run/dangernoodle/dangernoodle.sock` by default, via
POE::Component::Server::JSONUnix. Each call is a JSON request of a
command and its args, such as `job.create` or `job.sign`, and gets back
a status of `ok` with a result, or an error.

The daemon learns who is calling from the kernel's peer credentials on
the socket, not anything the client says, and checks every command
against the [ACL](acl.md). Anyone may connect, and the ACL decides what
they may do.

### Daemon and Endpoint

They never talk to each other directly. They share the database,
`base_dir`, the config, and the secret key, and that is all. The daemon
writes jobs and tasks, releases stages, and times tasks out. The
endpoint claims tasks, fills them in, and writes results back. Each
does its part in its own transactions, so a task is only ever claimed
once, however many endpoints are running.

### Endpoint and Agent

Every request comes from the agent, over HTTPS, so nothing listens on the
machines. Each carries `X-DangerNoodle-Name` and
`X-DangerNoodle-API-Key`. The server keeps only a SHA-256 hash of the
API key. The routes, under `/api/v1`:

- `register` :: Creates the instance with a registration key and
  returns its API key. The only route without the headers.
- `poll` :: Every poll interval. Says it is alive, with its hostname,
  version, boot time, keyring, job type limits, and whether it enforces
  signing. Gets back the tasks ready for it and the ones to cancel.
- `task/:id/pickup` :: Claims a task and gets what to run.
- `task/:id/start`, `task/:id/finish` :: When it started, then its
  state, exit code, times, and output.
- `task/:id/stream` :: A WebSocket for live output, when the job asked
  for it.
- `inventory`, `sneck` :: Reports.
- `cmdb` :: The instance's CMDB config, for agents with `cmdb_pull`.
- `agent_build/:sha256` :: A fatpacked agent, served only to an agent
  that has picked up an `agent_update` task for that build. See
  [Agent Updates](agent-updates.md).
- `ping` :: Checks that the server is reachable and the API key works,
  changing nothing. Used by the agent's self test.

Results go to the agent's outbox before upload, so they survive the
endpoint being down or the agent restarting.

## A Job From Start to Finish

1. Create :: `dangernoodle job create` calls `job.create`. The daemon
   checks the ACL against every target, resolves the targets to
   instances, and makes one task per instance. It builds the job's
   signing payload, pinning the secrets and CMDB configs each instance
   will get, and stores it encrypted.
2. Hold or release :: With `required_signatures` set and a job type not
   in `unsigned_job_types`, the job is created `awaiting_signatures` and
   its first stage held, so agents see nothing. Otherwise the first
   stage is released at once.
3. Sign :: `dangernoodle job sign` fetches the job, payload included
   when the ACL allows it, shows it for review, signs the exact payload
   string with `ssh-keygen -Y sign` locally, and sends only the
   signature back with `job.sign`. The daemon checks it, stores it with
   who signed and the key's fingerprint, and releases the first stage
   once enough people have signed.
4. Poll :: On its next poll, the agent is told the task is ready.
5. Pickup :: The endpoint fills in secrets and CMDB configs for that
   instance, decrypts the payloads, and checks what it filled in against
   the pins. If anything changed since the job was made, it errors the
   task and returns 409. Otherwise it claims the task and replies with
   what to run, plus the payloads and signatures. See
   [The Task Reply](#the-task-reply).
6. Check :: With signing on, the agent checks the signatures, and works
   out what to run from the payload, not from what the server sent
   beside it. See [How Agents Check It](#how-agents-check-it).
7. Run :: It runs the task in its own temp dir, polling meanwhile to
   see if it was canceled, and streams output if asked.
8. Report :: The result goes to the outbox, then to `finish`. The
   endpoint stores the output under `base_dir` and the state in the
   database.
9. Afterwards :: The daemon releases later stages, advances chains, and
   times out tasks not picked up or finished in time. See
   [Rollouts](rollouts.md) and [Job Chains](jobs/chains.md).

Crons follow the same path from step 2, made by the daemon when they
fire rather than by a person.

## How Signing Works

Signing moves trust off the server. The server writes down exactly what
a job will do, as a JSON string called the payload. People sign that
string with their own SSH keys, on their own machines. Each agent checks
the signatures against keys it was given by hand or in an earlier signed
job. The server stores and relays signatures, but has no key that makes
them, so whatever it changes stops verifying.

[Signing](signing.md) covers turning it on and using it. This is how it
works underneath.

### SSH Signatures

All signing is OpenSSH's `ssh-keygen -Y`, the SSHSIG format.

- What is signed :: Not the payload itself, but a blob of the magic
  string `SSHSIG`, a namespace, the hash algorithm, and the SHA-512 hash
  of the payload. A signature is only good for those exact bytes under
  that namespace.
- What a signature holds :: The signature and the public key that made
  it, armored as a `-----BEGIN SSH SIGNATURE-----` block. It says which
  key signed, not whose key it is.
- Whose key it is :: That comes from an allowed signers file, lines of
  a principal, options, and a public key, such as
  `jdoe namespaces="dangernoodle-job" ssh-ed25519 AAAA...`.
  `-Y find-principals` maps the key in a signature to its principals,
  and `-Y verify -I PRINCIPAL -n NAMESPACE` checks the signature,
  honoring the line's `namespaces` and `valid-before`.
- Without a file :: `-Y check-novalidate` only checks the signature is
  good for the bytes and namespace, and gives the key's fingerprint.

Namespaces keep one kind of signature from passing for another.

- `dangernoodle-job` :: Jobs, crons, and templates.
- `dangernoodle-key` :: Proving you hold a key when adding or removing
  it from the key table.
- `dangernoodle-evidence` :: [Evidence documents](evidence.md).

Only Ed25519, ECDSA (hardware `-sk` keys included), and RSA keys of
3072 bits or more are accepted. Signatures over 16 KiB are refused.

### The Payload

Each job's payload is built once, when the job is created, by JSON with
`ascii` and `canonical` on, so it is pure ASCII, non-ASCII characters
escaped, keys sorted. That string is what gets signed, stored, handed
out, and verified. Nothing ever rebuilds it to compare, so how a JSON
encoder orders or escapes things does not matter.

It is stored sealed with the secret key, AES-256-GCM bound to a label
such as `payload 42`, so a stored payload cannot be decrypted as
another job's or another kind. Only users with `job.sign` or
`secret.use` covering every instance in the job can see it, as its
hashes could be used to guess weak secrets offline.

A job's payload, with whitespace added:

```json
{
   "job_details" : {
      "run" : "mysqldump --all-databases > /backup/all.sql",
      "secret_env" : { "MYSQL_PWD" : "db_password" }
   },
   "job_id" : 42,
   "job_type" : "shell",
   "not_after" : 1792086400,
   "not_before" : 1792000000,
   "salt" : "5d1f0c3a9e7b2846f0a1c9d3e5b7f2a46c8e0d1b3f5a7c9e2d4b6f8a0c1e3d5f",
   "server_data" : {
      "db:db:db-01" : {
         "env" : { "MYSQL_PWD" : "5bb5088b19700d83e982a0671256d3457fd2cf828ae2215aae8c3d32fe9b540e" },
         "files" : {}
      }
   },
   "targets" : [ "db:db:db-01" ],
   "version" : 1
}
```

- `version` :: 1.
- `job_id`, `job_type` :: The job.
- `job_details` :: As given when the job was made, before anything was
  filled in. Secrets are only named.
- `targets` :: Sorted full names of every instance with a task.
- `not_before`, `not_after` :: The window, in epoch seconds. From the
  job's start time (or creation time if none) to its expire time (or
  `signed_job_window` seconds later).
- `salt` :: 64 random hex characters, for the hashes.
- `server_data` :: Per target, what the server will fill in. See below.

### Pinning What the Server Fills In

Secret values and CMDB configs differ per instance and are only filled
in at pickup, and secrets must not be in anything people are shown. So
the payload cannot hold them. It holds a hash of each instead, made at
job creation from what each instance would get at that point.

```
sha256_hex( salt . "\0" . kind . "\0" . name . "\0" . value )
```

- salt :: The payload's salt, so hashes differ between jobs and cannot
  be looked up in a precomputed table.
- kind :: `env` or `files`.
- name :: The variable or file name. In a multi job, each step's are
  named `STEP/NAME`.
- value :: An env value as UTF-8 bytes. A file as its decoded bytes,
  not the base64 it is sent as.

Three places check them.

- The endpoint :: Before handing a task out, erroring it if a secret
  was edited or the CMDB synced since.
- `job sign` :: Fetches each instance's CMDB config and re-hashes it,
  so what the signer is shown is what will run.
- The agent :: The check that counts. See
  [How Agents Check It](#how-agents-check-it).

### Making a Signature

`job sign` asks the daemon for the job, which includes the payload
string if the ACL lets the signer see it. On a terminal it decodes it
to show what is being signed, then signs the string as it came, never a
copy it built itself.

1. It lists the keys in ssh-agent with `ssh-add -L` and picks one, by
   `--key` if more than one is loaded.
2. It writes that public key and the payload to a temp dir.
3. It runs `ssh-keygen -Y sign -U -n dangernoodle-job -f key.pub payload`.
   Given only a public key, ssh-keygen has ssh-agent do the signing, so
   the private key never leaves it, whether that is a forwarded agent, a
   password manager, or a hardware key. With `--key-path`, it is given
   the private key file instead.
4. It reads `payload.sig` back and sends only the signature, via
   `job.sign`.

Crons and templates are the same, except their payload is sent back
with the signature. The daemon rebuilds the payload from the cron or
template as it is now, with the salt from the one sent, and refuses the
signature if they differ, so nobody signs something stale.

### What the Server Does With a Signature

The daemon checks each signature as it is added, and keeps a list of
entries on the job: `signature`, `signed_by` (such as `nss:jdoe`),
`fingerprint`, `principals`, and `time`.

1. `-Y check-novalidate` against the payload gives the key's
   fingerprint.
2. With `allowed_signers` set in the config, `find-principals` and
   `verify` against it give the principals. A key not in it is refused.
3. With `signing_keys: table`, the fingerprint must be one of the
   signing user's keys in the key table, and without `allowed_signers`
   the user name becomes the principal.
4. The same `signed_by` or fingerprint signing twice is refused.

Signatures are counted by distinct principal when every entry has
principals, otherwise by entry. Once that count reaches
`required_signatures`, `awaiting_signatures` is cleared and the first
stage released.

None of this binds an agent. It exists so jobs are held until signed,
and mistakes such as a wrong key show up when signing rather than when
every agent refuses the job.

### Signed Crons and Templates

A cron or template is signed the same way, over a payload describing
what it will make jobs from, and its signatures are kept on it. When a
job is made from one, its payload and signatures are copied onto the
job, sealed as `cron payload 42` or `template payload 42`, and handed
out beside the job's own. The agent then checks the job against the
cron's or template's signature instead of needing the job signed.

- Cron :: When it fires, the daemon rebuilds its payload with the
  stored salt. Only if that is byte for byte what was signed, with
  enough signers and not past `sign_until`, does the job carry the
  cron's signatures. Otherwise the run is skipped.
- Template :: A job made from it carries its signatures only if it
  changes nothing signed: the same type and details (`dry_run` may be
  added), a run timeout no longer than signed, no CMDB configs,
  unchanged pinned links, and targets within the signed patterns.

Their payloads hold patterns rather than names, since the instances are
not known when they are signed, so agents match them against
themselves.

- `kind` :: `cron` or `template`.
- `version` :: 1.
- `cron_id` or `name` :: Which cron or template.
- `job_type`, `job_details` :: For a cron, with its template merged in.
- `targets` :: A hash of pattern lists: `slugs`, `groups`, `instances`,
  `os`, `os_releases`, and `kernels`. Group patterns match only the
  primary group.
- `min_interval` :: Seconds agents require between its runs, 0 for no
  limit.
- `not_after` :: From `sign_until`, epoch seconds. Null on a cron for
  never. Always set on a template.
- `run_timeout` :: Templates only. Agents use the shorter of this and
  the job's.
- `salt`, `secrets` :: Like `salt` and one target's `server_data` in a
  job's payload, covering the secrets it uses. On a template using no
  secrets, `salt` is `""` and `secrets` is empty.
- `links` :: Its pinned chain links, only there if it has any, each
  with `template`, `when`, `after_reboot`, `reboot_timeout`, `delay`,
  `barrier`, `require`, `only_succeeded`, and `delegate`.

As agents check the targets themselves, anything they cannot check,
such as CMDB var targets or per instance CMDB configs, cannot be in a
signed cron or template.

### Keyrings

Rather than editing `allowed_signers` on every agent, the server's key
table can be handed out in a `keyring_update` job.

- Getting a key in the table :: `key add` has the daemon make a
  challenge, a JSON string of the purpose, action, user, fingerprint, a
  random nonce, and an expiry, which must be signed by that key under
  `dangernoodle-key`. So nobody can add a key they do not hold.
- The job :: The keys, each a `user`, `public_key`, and optional
  `valid_before`, and the keyring's `not_after`, are put in the job
  details when it is created. So they are in its payload, and signing
  the job approves that exact list. It is checked like any other signed
  job, against the keys the agent already trusts.
- Installing it :: The agent keeps it in `keyring.json`, only taking one
  from a newer job ID than the one it has, so an old keyring cannot be
  handed out again. Each replaces the last.
- Using it :: For every check, the agent verifies against the lines of
  its own `allowed_signers`, then a line per keyring key, such
  as `jdoe valid-before="20270101000000Z" ssh-ed25519 AAAA...`.
  Once the keyring's `not_after` passes, its keys are left out.

### The Task Reply

A signed job reaches the agent in its pickup reply, trimmed here.

```json
{
   "id" : 1234,
   "job_id" : 42,
   "job_type" : "shell",
   "job_details" : {
      "run" : "mysqldump --all-databases > /backup/all.sql",
      "env" : { "MYSQL_PWD" : "hunter2" }
   },
   "run_timeout" : 3600,
   "stream" : false,
   "signed" : {
      "payload" : "{\"job_details\":{\"run\":\"mysqldump --all-databases > /backup/all.sql\",\"secret_env\":{\"MYSQL_PWD\":\"db_password\"}},\"job_id\":42,...}",
      "signatures" : [
         "-----BEGIN SSH SIGNATURE-----\n...\n-----END SSH SIGNATURE-----\n"
      ]
   }
}
```

- `job_type`, `job_details` :: What the server says to run, with
  secrets and CMDB configs filled in, `secret_env` merged into `env`
  and `secret_files` into `files` as base64. A signed task does not run
  these as given. See below.
- `signed` :: The job's own payload, unsealed, and its signatures, as
  a [Crypt::JSON::Sign](https://github.com/VVelox/Crypt-Json-Sign) document.
- `cron_signed`, `template_signed` :: The same for the cron or template
  the job is covered by, if any.
- `payload` :: The exact string signed, as a JSON string value.
- `signatures` :: One per signer. The agent works out who signed from
  its own files.

### How Agents Check It

A task of a type not in the agent's `unsigned_job_types` goes through
these, in order. Any failure refuses the task as errored, the reason in
its stderr.

1. Pick the payload :: `template_signed` if present, else
   `cron_signed`, else `signed`. If a template's or cron's checks fail,
   the job's own `signed` is tried, as it may also have been signed by
   hand.
2. Shape :: The payload is decoded to check it is a version the agent
   knows, is for this job, and has every field. Nothing in it is acted
   on yet.
3. Signatures :: The payload string is checked as is, against the
   signers described under [Keyrings](#keyrings). For each signature, `find-principals` finds who made it and
   `verify -I PRINCIPAL -n dangernoodle-job` checks it. Different
   principals are counted, each once, against `required_signatures`.
4. Targets :: For a job, its own name, or `signing_name` after a move,
   must be in `targets`. For a cron or template, the agent matches the
   patterns against its own name, OS, release, and kernel.
5. Window :: The current time must be between `not_before` and
   `not_after`, give or take five minutes.
6. Replay :: A job ID it has run before is refused, from
   `signed_jobs.json`. For a cron, the agent also checks `min_interval`
   from `cron_runs.json`. For a template, it checks the last 1000 jobs
   and `min_interval` from `template_runs.json`.
7. Pins :: Each pinned value must be in what the server sent and match
   its hash. What was not pinned is dropped.

It then runs the payload's `job_type` and `job_details`, with the
`secret_*` names removed and only the pinned values merged into `env`
and `files`. From the rest of the reply it uses only the shorter run
timeout and, for package, service, and repo jobs from a template,
`dry_run`.

## Where Trust Sits

- Without signing :: The agent runs whatever the server hands it,
  within its `job_types`. Whoever controls the server controls the
  machines.
- With signing :: Trust lives in each agent's `allowed_signers` and the
  keyrings it was handed in signed `keyring_update` jobs. A compromised
  server cannot change what runs, run it elsewhere, run it again, or
  hand out other secrets. It can still withhold a job, run it late
  within its window, stop it, hold back a keyring, or lie about output.
  See [What It Does Not Cover](signing.md#what-it-does-not-cover).
- Secrets :: Encrypted in the database with the secret key, and only
  leave the server in a pickup reply. Anything that can read the secret
  key (the daemon and every endpoint) can read every secret.
- Agents :: Each is known by its API key. Bad keys get a 401 and an
  audit log entry. What an agent reports of itself, inventory and the
  keys it trusts included, is only as good as that agent.
- People :: Known to the daemon by their Unix user, from the socket,
  and limited by the ACL. Every change is in the audit log and history.
