# Endpoint

`mojo_dangernoodle` is the HTTP(S) endpoint agents talk to. Agents poll
it for work, so nothing needs to listen on them. It is a Mojolicious
app, run with its prefork server.

```
mojo_dangernoodle prefork -l 'https://*:5443?cert=/usr/local/etc/dangernoodle/tls/server.pem&key=/usr/local/etc/dangernoodle/tls/server.pem'
```

The service files in `rc/` run it, on port 5443 with TLS by default. See
[rc/README.md](../rc/README.md) for the cert, renewing it with certbot,
and changing where it listens.

- It reads the same config as the daemon, from `DANGERNOODLE_CONFIG` or
  the default.
- It does not migrate the database. The daemon does that, so start it
  first.
- It needs to read `secret_key_file`, to fill in secrets and decrypt
  signing payloads, and write under `base_dir`, where task output goes.
- It writes an access log to `access_log_dir`. See
  [Audit and History](audit-and-history.md#the-access-log).

## TLS

Agents send their API key with every request, so the endpoint should
serve HTTPS, either itself or behind a reverse proxy that does. Agents
verify the cert, against the system's CAs or the `ca_file` in their
`agent.json`, and refuse plain HTTP unless `allow_http` is set there.

## Agent Auth

Every request but registration carries two headers.

- `X-DangerNoodle-Name` :: The agent's full name.
- `X-DangerNoodle-API-Key` :: Its API key.

Only the SHA-256 hash of each key is kept. A key matching the pending
key from an `api_key_update` job replaces the old one, which keeps
working until then. Bad keys get a 401 and are logged to the audit log,
with the client address.

A request that passes auth gets `X-DangerNoodle-Name` back, the name it
sent, so the agent can tell its key was taken by DangerNoodle rather
than a proxy in front of it. The agent only switches to a new key once
a reply has it.

## Routes

- `POST /api/v1/register` :: Registers with a registration key. Returns
  the full name and poll interval.
- `POST /api/v1/poll` :: Says it is alive, with its hostname, version,
  job type limits, keyring, boot time, and whether it enforces signing.
  Returns the poll interval, the tasks ready for it, and the picked up
  tasks whose job was canceled. Tells the agent its new name if it was
  moved. An agent pulling its CMDB config sends the revision it has and
  is told the one it should have.
- `POST /api/v1/cmdb` :: The instance's CMDB config, as a `cmdb_push`
  task would hand it out, for agents that pull it.
- `POST /api/v1/task/:id/pickup` :: Claims a task, returning what to run,
  with secrets and CMDB configs filled in, and for signed jobs and crons,
  the payload and signatures.
- `POST /api/v1/task/:id/start` :: Says when it started.
- `POST /api/v1/task/:id/finish` :: Uploads the state, exit code, times,
  whether it changed anything, and output. Inventory and sneck_fetch output is stored as their
  reports. For multi and ensure tasks, `step_results` says how each
  step went. For tasks with a confirm window, `rolled_back` and
  `rollback_detail` say whether it rolled back.
- `GET /api/v1/task/:id/stream` :: A WebSocket for streaming output while
  the task runs.
- `POST /api/v1/inventory` :: An inventory report.
- `POST /api/v1/sneck` :: A sneck cache.

The agent keeps results until they upload, so they survive the endpoint
being down. See `perldoc Monitoring::Sneck::DangerNoodle::Web` for
every field.

## Status Codes

What an agent gets when a request is not taken, as the access log and
the agent's log show them.

- `400` :: A malformed request, such as a name that is not valid or a
  missing field, or registering into a slug or group that does not
  exist. The body says which.
- `401` :: The name and API key do not match an instance. Logged to the
  audit log with the client address. See
  [An Agent Gets 401](troubleshooting.md#an-agent-gets-401).
- `403` :: A registration key that does not exist, is expired or used
  up, or may not be used for that name. Also a stream for a job that
  did not ask for one. See
  [Registration Keys](install.md#registration-keys).
- `409` :: The state does not allow it: registering a name that exists
  without reregistering, or one a moved instance's agent has not given
  up yet, picking up a task while paused or one no longer pending,
  finishing a task not picked up, a second stream for a task, or a
  signed job whose pinned secrets or CMDB configs changed, which also
  errors the task. See
  [Secrets and CMDB Configs](signing.md#secrets-and-cmdb-configs).
- `413` :: A result or report over `max_upload`.
- `500` :: The task could not be filled in, as a secret has no value or
  cannot be decrypted, a CMDB var is invalid, or its files cannot be
  built. The task stays pending and the endpoint logs why. Also any
  failure saving results, which the agent retries from its outbox.

## Reverse Proxies

Behind a reverse proxy, such as nginx terminating TLS, the client
address in the access log and audit log is the proxy's, unless the
endpoint is told to take it from `X-Forwarded-For`, via one of two
environment variables Mojolicious reads.

- `MOJO_TRUSTED_PROXIES` :: Comma separated addresses or CIDR networks of
  the proxies, such as `127.0.0.1,::1` or `10.0.0.0/8`. The headers are
  only used for connections from them, and the client address is the
  last entry in `X-Forwarded-For` that is not one of them, so clients
  cannot fake their address. Use this one. It needs Mojolicious 9.26
  or newer. Older ones ignore it and only know `MOJO_REVERSE_PROXY`.
- `MOJO_REVERSE_PROXY` :: If true, the headers are used for every
  connection. Anyone who can reach the endpoint directly can then set the
  address they are logged as, so only use it if nothing but the proxy can
  reach it.

Either also takes `https` from `X-Forwarded-Proto`. Have the endpoint
listen only where the proxy can reach it, such as
`http://127.0.0.1:8080`. The proxy must add the client to
`X-Forwarded-For`, and for streaming, pass WebSocket upgrades for
`/api/v1/task/<id>/stream` and allow idle connections of a couple
of minutes, as agents only ping after 60 seconds without output. See
[rc/README.md](../rc/README.md#reverse-proxy) for an nginx example and
setting these in the service files.

## Running More Than One

Several endpoints may run against the same database, such as one per
site, as long as each can read the secret key and write the same
`base_dir`, such as over NFS. Only one management daemon should run, as
it alone sweeps timeouts, fires crons, and prunes.
