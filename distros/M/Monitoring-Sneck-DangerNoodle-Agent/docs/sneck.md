# Sneck

If [Monitoring::Sneck](https://github.com/VVelox/Monitoring-Sneck) runs
on the machine, the agent sends its cache to the endpoint, which keeps
the check and compliance results and their history. Nothing needs
setting up beyond sneck itself writing its cache.

## Sending

The agent looks at the cache every 5 minutes and sends it if the
results changed, or a day has passed. Run times, when checks ran, and
debug checks do not count as changes, so a steady machine sends once a
day. A `sneck_fetch` job, or `agent_dangernoodle sneck -p`, sends it
right away.

If the cache has not been modified in over an hour, sneck has likely
stopped, so the agent stops sending it and logs why. The server then
flags the instance as stale. No cache at all is skipped quietly, as not
every machine runs sneck.

`agent_dangernoodle sneck` shows the cache's age and when it was last
sent.

## Settings

- `sneck` :: `false` to stop sending. `sneck_fetch` jobs still work.
- `sneck_cache` :: The cache. Default is `/var/cache/sneck.cache`.
- `sneck_interval` :: Seconds between looks at the cache. Default is 300.
- `sneck_resend` :: Seconds after which it is sent even if unchanged.
  Default is 86400.
- `sneck_stale` :: Seconds without the cache being modified before it is
  no longer sent. Default is 3600. Keep it above how often sneck runs.

## Sneckaries

A rollout's canaries can be checked through sneck.
After such a task finishes, the agent waits for sneck to run again, then
checks the sneck checks and compliance tests asked for, and sends the
outcome with the task's result.

- `passed` :: Each pattern matched at least one check or compliance
  test, and all of them are ok. A compliance test waived by the sneck
  config counts as ok.
- `failed` :: Something matched was not ok, a pattern matched nothing,
  or the task was canceled or the agent stopped while waiting.
- `timed_out` :: sneck did not run again in time, 420 seconds unless the
  job says otherwise.

Patterns are whole names, globs with `*`, or regexes wrapped in `/`,
matched against check names, and compliance test names and controls. A
`check:` or `compliance:` prefix limits one to that kind, such as
`compliance:CIS-5.*`.

The run counts if it is newer than the end of the task, going by the
time in the cache, or its mtime without one. sneck needs to run often
enough to get there before the timeout, such as from cron every few
minutes.
