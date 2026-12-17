# Signing Keys and Keyrings

## Signing Keys

Users keep the SSH keys they sign with in the key table, under their
Unix user name.

```
dangernoodle key add
dangernoodle key add --key yubikey -c yubikey
dangernoodle key add --valid-before 2027-06-30 -c contractor
dangernoodle key list
dangernoodle key list -a
dangernoodle key history SHA256:...
dangernoodle key remove --key yubikey
dangernoodle key remove SHA256:... --force
dangernoodle key export > allowed_signers
```

- The key :: Comes from ssh-agent, the same as for `job sign`, so
  `ssh-add` it first. `--key` picks one by fingerprint or comment when
  more than one is loaded, and `--key-path` names a key file, its `.pub`
  beside it, for when there is no agent. `key remove` also takes a
  fingerprint or ID.
- `-c` :: A comment to note what the key is, such as `yubikey`. Defaults
  to the comment on the key.
- `--valid-before` :: When the key stops counting, for contractors and
  the like. Anything PostgreSQL takes as a time, in the future.
  Optional.
- Proof :: Adding or removing a key first signs a challenge from the
  daemon with it, under its own `dangernoodle-key` namespace, so nobody
  can claim someone else's key, and a job signature cannot be passed off
  as a proof, or the other way round. A challenge is good once, for
  five minutes.
- Types :: Ed25519 or ECDSA, including their `-sk` hardware forms, or RSA
  of 3072 bits or more.
- Force :: `--force` removes any key without proof, for lost or stolen
  ones, and needs `key.admin`.
- Listing :: Everyone may list their own keys and their history. `-a`
  lists everyone's and `-u` the given users', which, like exporting,
  need `key.list`.

`key export` prints the table as an allowed signers file, to hand out to
agents by other means, such as config management. Each key is under its
user name, with `valid-before` in UTC. Expired keys are left out. `-u` limits it to some
users. Keyrings hand them out via a signed job instead.

## Keyrings

A `keyring_update` job hands agents the keys in the key table. When it
is created, the current keys are filled in, so signing it approves that
exact list. It needs signing like any other job, so the people agents
already trust decide which keys get added.

```
dangernoodle job create -t keyring_update -s '*' --sign
dangernoodle job create -t keyring_update -g web --keyring-user jdoe,asmith
```

- `--keyring-user` :: Only hand out the keys of these users, given more
  than once or comma separated. Without it, every key in the table goes
  out. Creating the job fails if that comes to no keys.
- Review :: On a terminal, `job sign` lists the keys by user and
  fingerprint, marking what was added, removed, or had its `valid-before`
  changed since the last keyring an agent installed.
- Serial :: The job ID is the keyring's serial, and agents only take a
  newer one, so an old keyring cannot be handed out again.
- Reruns :: Fill the keys in again from the table.
- Lifetime :: With `keyring_lifetime` set, keyrings run out, after which
  agents stop counting their keys. Off by default.
- Status :: Agents say which keyring they have when they poll, shown by
  `instance list` and `instance show`, and `extend` counts how many are
  behind or have one that ran out.

Agents count a keyring's keys alongside their own `allowed_signers`,
which stays the root of trust, and only take keyrings with
`allowed_signers` set.

## Revoking a Key

1. Remove it from the key table, with `--force` if it was lost.
2. Push a new keyring with a signed `keyring_update` job.
3. For agents trusting it via their own `allowed_signers` file, remove it
   there.

Until an agent gets the new keyring, it still trusts the old key. A
keyring lifetime puts a limit on that, and `extend` shows agents that are
behind.

Agents report the keys they trust, from `allowed_signers` and the
keyring, so `trust` shows which still trust it.

```
dangernoodle trust summary
dangernoodle trust list --status removed
```

- current :: In the key table and not run out.
- removed :: Was in the key table, but no longer is. These are the ones
  to fix.
- expired :: It, or the keyring it came in, has run out.
- unknown :: The key table never had it, such as one put in
  `allowed_signers` by hand.

`trust summary` lists each key, removed ones first, with how many agents
trust it via `allowed_signers` and via a keyring, then the agents
enforcing signing whose keyring is older than the newest keyring any
agent has taken, and those not enforcing signing at all. It is only what
agents say of themselves, so a compromised agent can say anything.
`--key` matches the fingerprint, or with `key.list`, the user. It needs
`inventory.list`.
