# Secrets

Passwords, keys, and the like can be stored as secrets and used by jobs
by name, so the values never sit in the job, its history, or anything
the CLI shows. The endpoint fills them in when an agent picks up the
task, so they only ever leave in that reply.

```
dangernoodle secret create db_password -g db -d 'backup user'
dangernoodle job create -t shell -r 'mysqldump --all-databases > /backup/all.sql' -g db \
    --secret-env MYSQL_PWD=db_password
dangernoodle job create -t script --script deploy.sh -g web --secret-file id_deploy=deploy_key
```

## Using Them

- `--secret-env NAME=secret` :: Sets an environment variable to the
  secret's value. For shell, script, and ansible jobs.
- `--secret-file file=secret` :: Puts a file holding the secret in the
  temp dir the job runs in. For script and ansible jobs.

A name may not be used by both a plain `-e` or `-f` and a secret. Jobs and
crons naming secrets need the `secret.use` permission, along with the
`job.create` one, covering every instance they target.

A CMDB system's `users` var may name a secret holding a password hash,
as `password_hash_secret`. See
[Users From the CMDB](cmdb/users.md#password-secrets).

## Storing Them

```
dangernoodle secret create db_password -g db -d 'backup user'
dangernoodle secret create deploy_key --value-file ~/.ssh/deploy_key -d 'deploys'
dangernoodle secret edit db_password --value
dangernoodle secret edit db_password -n backup_db_password
dangernoodle secret list
dangernoodle secret show db_password
dangernoodle secret history db_password
dangernoodle secret delete db_password
```

- Values :: Read from standard input, with a prompt that does not echo
  on a terminal, or from `--value-file`, never the command line, so they
  do not end up in shell history or `ps`. A trailing newline is removed
  from a value typed or piped in, but kept from a file. On edit,
  `--value` asks for a new one.
- Encryption :: Values are encrypted with AES-256-GCM, bound to the
  secret, using the key in `secret_key_file`, which the daemon makes the
  first time it is needed. A copy of the database alone does not give
  them away. Back the key file up somewhere safe, as losing it loses
  every value.
- Scope :: `-s`, `-g`, and `-i` limit which instances a secret may be
  used on. A job may only use it if every instance it targets matches,
  checked when the job is made and again at pickup.
- Never shown :: Values are never returned by any command, and history
  only says a value changed.

If a secret has no value, or cannot be decrypted at pickup, the task is
left pending instead of being handed out without it.

## Rotating Them

`secret where` lists what uses a secret before it is changed, and which
hosts still have the old value after.

```
dangernoodle secret where root_pw
```

- Systems :: CMDB systems naming it in `users` as `password_hash_secret`
  or in `bmc` as `password_secret`, and how many hosts that is.
- Stale :: A system whose host has not had a `user_config`,
  `bmc_config`, or ensure task (not a dry run) end ok since the value
  last changed. It still has the old value until one runs.
- Crons, templates, and jobs :: Those naming it in `secret_env` or
  `secret_files`, the jobs being those still pending or running.

Systems the ACL does not let you list are counted but not named.

## Exporting

`config export` includes secrets' names, descriptions, and scopes, never
their values, so secrets missing on import are skipped, to be created by
hand. See [Export and Import](export-import.md).

## Caveats

- Output is not scrubbed. A task that prints a secret puts it in its
  output, readable by anyone with `job.results`.
- The agent gets the value, so anyone with root on it can see it.
- For signed jobs, the value as of when the job was made is pinned, so
  editing a secret makes pending signed jobs using it error at pickup.
  See [Signing](signing.md#secrets-and-cmdb-configs).
