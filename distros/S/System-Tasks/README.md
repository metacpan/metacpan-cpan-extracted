# System::Tasks

Runs tasks described by a hash: commands, scripts, and playbooks, and
setting a host up via [System::InvAndConf](https://github.com/VVelox/System-InvAndConf),
such as packages, services, users, files, and its config units.

```perl
use System::Tasks;

my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
my $result = $tasks->run(
    task       => { id => 4, job_type => 'package', job_details => { action => 'install', packages => ['tmux'] } },
    output_dir => '/var/db/tasks/out/4',
);
# { state => 'ok', exit => 0, changed => 1, start_time => ..., end_time => ... }
```

Each task runs in its own temp dir, with its output written to
`stdout`, `stderr`, and `combined` as it comes. A run timeout, cancel
checks, and a stop flag kill the whole process group. A task may have a
confirm window, after which what it changed is put back unless the
caller says it was confirmed, guarding against a change that cuts the
host off.

## Task Types

Each job type is a module, `System::Tasks::Type::JOB_TYPE`, so more can
be added by installing one. These come with it:

- shell, script, ansible :: Run a command, a script, or a playbook
  against the local host.
- reboot :: Schedule a reboot.
- inventory :: Write out the host's inventory as JSON.
- multi :: Run several tasks as steps of one, with `when` conditions and
  steps run only on a rollback. A step may not be a multi or ensure.
- ensure :: Set a machine up from its config vars, in order, as a multi
  task.
- gen_config :: Set several System::InvAndConf config units up in one
  task, as the library plans them.
- package, package_upgrade :: Install, remove, upgrade, refresh, hold,
  or unhold packages.
- service :: Start, stop, restart, reload, enable, disable, mask, or
  unmask services, or set or unset their vars.
- repo :: Add, remove, enable, or disable a package repo.
- files_deploy :: Write and delete files, only under the paths allowed,
  restarting or reloading the services they notify.
- package_config, repo_config, service_config, user_config,
  network_config, locale_config, boot_config, bmc_config :: Set
  packages, repos, services, users, the network, the locale, the boot
  loader, or the BMC up from a config.
- Any other config unit's, such as kernel_config or time_config :: Set
  that System::InvAndConf config unit up from its config.

The types set up from a config take it as a plain hash in
`job_details->{config}`, as their System::InvAndConf planner takes it,
flags such as `force` and `allow_remove` included. The other job
details are `dry_run`, and `confirm`, `confirm_paths`, and
`confirm_notify`, which network_config needs, see its docs.

See `perldoc System::Tasks` for the task hash, the types, and how to
write one.

## Install

### From Source

Install [System::InvAndConf](https://github.com/VVelox/System-InvAndConf)
first, then:

```
git clone https://github.com/VVelox/System-Tasks.git
cd System-Tasks
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

### FreeBSD

```
pkg install p5-JSON p5-JSON-XS p5-File-Slurp p5-Mojolicious p5-App-cpanminus
cpanm System::Tasks
```

### Debian

```
apt-get install libjson-perl libjson-xs-perl libfile-slurp-perl libmojolicious-perl cpanminus
cpanm System::Tasks
```
