# Job Chains

A chain is a job followed by more jobs, each run on an instance once the
one before it has ended there. It is for what one
[multi](multi.md) task cannot do, mostly waiting for a reboot, such as
upgrade, reboot, then verify once the agent is back.

```
dangernoodle template create reboot -t reboot --reboot-delay 1
dangernoodle template create verify -t shell -r 'uname -r; uptime'
dangernoodle template create upgrade -t package_upgrade --full -g web \
    --link reboot --link verify,after-reboot,reboot-timeout=15m
dangernoodle job create -T upgrade --canary-count 1 --batch 25%
dangernoodle job show 42
```

## Links

Each link after the first job names a template its job is made from,
and says how it follows the one before. A chain may have up to 8 links.

- `when` :: `succeeded`, the default, `failed`, or `always`. Succeeded
  is `ok` with any sneckary passed. Failed is any other end but
  canceled.
- `after-reboot` :: Wait until the instance has booted since the task
  before was picked up, going by the boot time its agent sends with each
  poll.
- `reboot-timeout` :: How long to wait for that reboot, 1 minute to 1
  day, default 1 hour. Past it the task is `no_reboot`, a failure. Only
  with `after-reboot`.
- `delay` :: How long to wait after the task before ended, up to 1 day.

On the command line a link is `--link TEMPLATE[,OPTION...]`, given once
per link in order. Ages are written as for other options, such as `15m`
or `1h`. `--no-links` clears a template's links.

```
--link reboot
--link verify,after-reboot,reboot-timeout=15m
--link collect-logs,when=failed
--link warm-cache,when=always,delay=5m
--link web-step,barrier,require=90%,only-succeeded
--link lb-drain,delegate
```

Only the linked template's job type, details, name, description, note,
ticket, timeouts, streaming, and CMDB settings are used. Its own links
are not, nor its targets unless the link is a barrier or delegated, nor
its stages unless a barrier.

## Barriers

A link with `barrier` runs on its template's own targets, in its own
stages, as one job, once everything before it in the chain is done,
rather than following each instance. For example, upgrading the db
hosts, then the web hosts in batches, then reloading the load balancer.

```
dangernoodle template create web-step -t package_upgrade --full -g web --batch 25% --max-failures 1
dangernoodle template create lb-reload -t service --action reload --service haproxy -i lb-01
dangernoodle job create -t package_upgrade --full -g db \
    --link web-step,barrier,require=90% --link lb-reload,barrier
dangernoodle job chain 42
```

- `barrier` :: Run on the template's targets, as their own job.
- `require=` :: How many tasks of the job before must be ok for it to
  count as succeeded, `all`, the default, a count, or a percent from 1%
  to 100%, rounded up. A job before with no tasks counts as succeeded.
- `only-succeeded` :: Leave out its instances that were not ok in the
  job before.

Its targets are resolved and its tasks made with the chain, all held.
It waits while anything before it has tasks waiting or running, or is
halted, then for its `delay`. Then `when` is checked against the job
before it as a whole. If that is met, the barrier's first stage is
released, its canaries, batches, and `--max-failures` working as for
any job. If not, it and what follows it are canceled, saying how many
were ok of how many needed. Links after a barrier follow its tasks per
instance, as after the first job. `after-reboot` is not for barriers,
and a link cannot be both a barrier and delegated.

## Delegates

A link with `delegate` runs on the one instance its template targets,
once per instance coming through, rather than on each. For example,
draining each web host on the load balancer, upgrading it, then putting
it back.

```
dangernoodle template create lb-drain -t shell -i lb-01 -r 'drain "$DANGERNOODLE_FOR_HOSTNAME"'
dangernoodle template create lb-undrain -t shell -i lb-01 -r 'undrain "$DANGERNOODLE_FOR_HOSTNAME"'
dangernoodle job create -t shell -r uptime -g web --batch 2 \
    --link lb-drain,delegate --link upgrade --link lb-undrain,delegate
```

Here the first job, `uptime`, only checks each host is up before it is
drained, and `upgrade` is a template doing the upgrade itself. A
delegated link's template must match exactly one instance when the chain
is made, so a pair of load balancers takes a link each. Each of its
tasks follows the task before it on the instance it runs for, and the
links after it carry on with that instance. How many are drained at once
is up to the first job's batches, as each runs as soon as its instance
gets there, one at a time on the agent.

The task gets the instance it runs for in its environment:

- `DANGERNOODLE_FOR_FULL_NAME`, `DANGERNOODLE_FOR_SLUG`,
  `DANGERNOODLE_FOR_GROUP`, `DANGERNOODLE_FOR_INSTANCE` :: Its names.
- `DANGERNOODLE_FOR_HOSTNAME` :: The hostname its agent sent, left out
  unless it looks like a hostname, as the agent chooses what it reports.

None of these are signed, so quote them and treat them as input.
`job show` gives each task's `for_full_name`. `after-reboot` and
`barrier` are not for delegated links.

## How It Runs

The whole chain is made when the job is, each link a job of its own,
with every task held. A link runs on the instances the one before it
got a task on, less those whose agents do not run its job type or that
its CMDB settings leave out, so an instance's chain ends there.

Each instance moves on by itself. Within `sweep_interval` of its task
ending, the next one is released, canceled if `when` does not match that
ending, or left waiting for its reboot or delay. web-01 does not wait
for web-37.

- Rollouts :: Canaries, batches, and `--max-failures` are for the first
  job. A halt stops the chain of every instance it held back, and
  `job release` brings them back.
- Deleted instances :: A held task of a deleted instance is canceled,
  along with the rest of its chain. So is a delegated task when the
  instance it runs for is deleted.
- Canceling :: Canceling any job of a chain breaks it, so the links
  after it are canceled too, barrier and delegated ones included, even
  on instances outside the canceler's `job.cancel`. `job.cancel` is
  only checked against the job canceled.
- Signing :: Each link needs signing like any other job. A link from a
  signed template whose signature covers it is not held. A held link is
  signed with `job sign`, its window starting when the chain is made.
  See [Signed Chains](../signing.md#signed-chains).
- Reruns :: See [Reruns](#reruns).

`dangernoodle extend` counts chains still going, and those going longer
than `chain_max_age`, a day by default, as stale, so LibreNMS can alert
on one stuck. A chain is pruned as a whole, once every job of it is past
`prune_jobs`.

`job chain ID` sums up the chain of any job in it, a row per job.
Whoever may show one job of a chain sees all of it in outline, see
[Permissions](../acl-permissions.md). `job show` lists it too, along
with each task's `parent_task_id` and `chain_reason`, why it was
canceled or failed. `job list --chain ID` lists every job of the chain.

## Reruns

A link, any job of a chain but the first, cannot be rerun alone, as it
would lose what it followed, such as the reboot it waited for or the
instances a delegated link ran for. Instead `--with-links` reruns it
with the links after it, as a new chain. The rerun waits until the old
chain, and every chain rerun from it or that it was rerun from, has no
job still waiting, running, or halted. A halted job counts as still
going, as it may be released.

```
dangernoodle job rerun 44 --failed --with-links --dry-run
dangernoodle job rerun 44 --failed --with-links
```

- Instances :: Those its chain reached, or with `--failed`, those whose
  task there failed, including `no_reboot`. A delegated link reruns for
  the instances it ran for, again on its template's one target, and
  needs its job type's `job.create` on them too. It cannot be staged.
  A delegated first job reruns delegated, with or without
  `--with-links`.
- The first job :: Runs once released, like any rerun, so its own
  `when`, `delay`, and `after-reboot` are dropped. If a reboot never
  came, rerun from the reboot link instead. The staging options stage
  it. A barrier keeps its batch and max failures unless staged anew, but
  not its canaries, as they may not be among those rerun.
- The links after it :: Made from their old jobs, not their templates as
  they are now, each with `rerun_of` set to its old job. A barrier is
  resolved on its targets again and waits on the new chain. A `require`
  count higher than the tasks of the job before it counts as all of
  them, as the new chain may be smaller.
- Signing :: Each job of the rerun is covered by its own template's
  signature, the same as a link is. When the rerun starts from the
  first job, its template's signature only covers it if the links the
  template pinned are the ones the chain was made with. A template
  changed since no longer covers its job, which is then held.

Rerunning the first job without `--with-links` makes a job of its own,
without the chain.

## Templates, Crons, and Git

Templates and crons take `--link` and `--no-links` the same way. A job
or cron given any links replaces the template's, and
`cron edit --reset links` goes back to it. Crons need the `job.create`
permissions of their links too, covering what they target, as do
template edits for the crons using them.

A template a link names cannot be renamed or deleted. Templates synced
or imported together may link to each other in any order, but once the
sync or import is done every link must name a template that exists. A
sync leaves a template or cron linking to a missing template as it was,
listed with the reason, and an import with one fails.

In `files_dir/jobs`, links are a `links` list, each with the keys
`template`, `when`, `after_reboot`, `reboot_timeout`, `delay`,
`barrier`, `require`, `only_succeeded`, and `delegate`.

```yaml
job_type: package_upgrade
group_targets: [ web ]
job_details:
  full: true
links:
  - template: reboot
  - template: verify
    after_reboot: true
    reboot_timeout: 900
```

## Permissions

Creating a chain needs the `job.create` permission of each link's job
type, covering the instances it targets, the same as making each job by
itself.
