# Plan and apply

Every change goes through two stages. `plan` works out what to do and
changes nothing. `apply` does it. This page covers what a plan holds,
how steps are run, and what stops them.

## Why two stages

- Dry runs :: A plan can be made without root and shown to someone
  before anything happens.
- Review :: A caller can inspect, log, or refuse the steps before
  applying them.
- No lost edits :: An `edit` step remembers what the file said when it
  was planned. If someone changed the file in between, the edit fails
  rather than overwriting their change.
- Testable :: A plan is made from facts, and facts can be made up, so a
  unit's logic can be tested on any host.

## A unit's plan

Every unit starts its plan with
`System::InvAndConf::Steps::start_plan`, which:

1. Calls the unit's `check_config`, and dies listing the errors if
   there are any.
2. Gets the facts from the unit's `facts`, unless `facts` was given.
3. Dies if the facts say it isn't root, unless this is a dry run.

It returns an empty plan:

```perl
{ dry_run => 0, steps => [], not_run => [], skipped => [] }
```

- dry_run :: 1 if nothing is to be done.
- steps :: The steps to do. Always empty for a dry run.
- not_run :: The steps a dry run would have done. `add_steps` puts them
  here instead of `steps` when `dry_run` is set, so a dry run can be
  applied safely: there is nothing in it to run.
- skipped :: What was left out, each `{ kind, name, why, fail }`.

A unit may add its own keys, such as Boot's `reboot_needed`.

A unit that changes things inside jails as well, such as Users::Config
and Mounts, takes them under `jails` in its config, and its `facts`
gives what it needs of each under `jails` too, so one plan covers the
host and every jail.

### Skipped, and failing a plan

`Steps::skip` records something left out. Its last argument, `fail`,
says why:

- fail false :: There was nothing to do, such as a module already
  loaded.
- fail true :: The config can't be done here, such as a kernel module
  that isn't available. The plan still holds the steps that can be
  done, but applying it never returns `ok`.

## Steps

A step is a hash ref. Every step has:

- name :: What it does, such as `write` or `restart`.
- summary :: A line for people, such as `restart chronyd`.
- kind, item :: What sort of thing it is for, and which one, such as
  `daemon` and `chronyd`. For reports, not for running.

A command step also has:

- command :: The program and its args, an array ref. Run without a
  shell.
- env :: Set by `add_steps` if not given: `LC_ALL=C` and `PATH` from
  `$System::InvAndConf::Steps::PATH`.
- stdin, run_as, arg_file :: What to feed it, which user to run it as,
  and contents for a temp file whose path is added as the last arg, for
  what must not show on a command line, such as passwords.
- ok_exits :: Exit codes that count as done. Default :: `[0]`
- fail_pattern :: A regexp. If it matches the output of a command that
  exited fine, the step fails. For tools that say they failed but exit 0.
- expect :: Strings that must each start a line of the output, followed
  by whitespace, or the step fails.

A file step has a `path` and a `name` of:

- write :: Writes `content`, with `mode`. Default mode :: 0644
- edit :: Writes `content`, keeping the file's mode and owner. Fails if
  the file no longer says `original`.
- delete :: Removes the file. Done if it's already gone.
- mkdir :: Makes the dir and its parents, mode 0755.
- symlink :: Points `path` at `target`, replacing what is there.

Files are written to a temp file in the same dir and renamed into
place, so a reader never sees half a file, and a symlink at the path is
replaced rather than written through. For a file inside a jail, `root`
and `relative` are used instead of `path`, and the step fails if the
path is reached through a symlink inside the jail. That stops a jail's
owner from pointing a file at something on the host.

`Steps::file_step` works out the right one of `write`, `edit`, or
nothing for a file that should hold some text, and most units use it.

`add_steps` dies on a step that isn't well formed, so a unit's mistake
is found when planning, not halfway through applying.

## Running steps

`Steps::apply` runs the steps in order. A failed step doesn't stop the
rest, except as these say:

- group :: Once a step in a group fails, the later steps of that group
  are not done. Steps that all build on each other go in one group.
- needs :: A group, or array ref of groups. The step is not done if one
  of them failed, such as a restart that needs its config written.
- timeout :: Seconds all the steps together may take. Once it runs out,
  the command running is killed and the steps left are not done.
  Default :: 600

For example, a daemon's config and its restart:

```perl
{ name => 'edit',    group => 'servers', path => '/etc/chrony/chrony.conf', ... },
{ name => 'restart', needs => 'servers', command => [ 'systemctl', 'restart', 'chrony.service' ], ... },
```

If the edit fails, the restart is not done, and its result says
`not done, as servers, which it needs, failed`.

### Checks and putting files back

A command step with `check` set checks the files of its group, such as
`testparm` for a Samba config. If it fails:

1. Each file step of that group done so far is undone, latest first. A
   `write` is removed, and an `edit` put back to its `original`.
2. Its `rerun`, a command, is run if given, so what was there before
   goes back into effect.

So a config the daemon would reject never stays in place.

### What apply returns

```perl
{
    ok    => 0,
    steps => [
        { name => 'edit', group => 'fstab', path => '/etc/fstab', state => 'failed', exit => 1, output => '...' },
        { name => 'mount', state => 'not_done', exit => -1,
          output => "not done, as fstab, which it needs, failed\n", ... },
    ],
}
```

- ok :: 1 only if every step was done and nothing in `skipped` fails
  the plan.
- state :: `done`, `failed`, or `not_done`. Not done means it never
  ran: something it needed failed, time ran out, or the run was stopped.
- exit :: The command's exit code. For a file step, 0 if done, else 1.
  1 for a command failed by its output. -1 if it couldn't be run, timed
  out, or was not done.

### Hooks

`Steps::apply` takes code refs for callers that want to watch or run
the steps themselves:

- on_output :: Called with each chunk of output as it comes, and a
  second arg, true if it is about something that failed.
- before, after :: Called with each step before it is done, and with
  the step and its result after.
- run :: Runs a command step in place of `run_step`, such as one
  streaming output elsewhere. It gets the step and the seconds left,
  and returns the exit code, the output, and true if the rest are to be
  stopped, such as when the run was cancelled.

## Across units

`System::InvAndConf->plan` plans each unit given a config, in the order
`System::InvAndConf->config_units` lists them. A unit that dies while
planning is put in `skipped`, with the reason in `errors`, and the rest
are still planned.

Each unit is also given `planned`, the plans of the units before it.
That lets a unit count on what an earlier one will do, such as a home
dir on a dataset the zfs unit is about to make. It must not be changed.
A unit that reads another's plan names it in its `after` or `needs`,
so it is sure to come after it.

`System::InvAndConf->apply` applies each planned unit in order. A unit
is not applied if one it needs failed or couldn't be planned. Its
`needs` both orders it after those units and stops it if one fails,
while `after` and `before` only order it. So users, which `needs =>
[qw(zfs mounts)]`, is not applied if zfs fails, and services, only
`after => ['users']`, is applied either way.

```perl
my $plan = System::InvAndConf->plan(
    config  => { zfs => { ... }, mounts => { ... } },
    dry_run => 1,
);
# { order => [qw(zfs mounts)], plans => { zfs => {...}, mounts => {...} }, skipped => [], errors => {} }

my $result = System::InvAndConf->apply($plan);
# { ok => 0, results => { zfs => { ok => 0, steps => [...] } },
#   errors => { mounts => 'not applied, as zfs failed' } }
```

Here `timeout` is per unit, not for the whole run, and a hash ref under
a unit's key, such as `services => { timeout => 1800 }`, goes only to
that unit.
