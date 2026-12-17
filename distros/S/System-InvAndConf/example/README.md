# Examples

## System-InvAndConf-Motd

A small add-on distro that adds a `motd` area, covering the message of
the day. It does very little on purpose, so the parts the Extending
section of System::InvAndConf's POD describes are easy to pick out. It
runs on Linux and FreeBSD.

### The files

- lib/System/InvAndConf/Motd.pm :: The entry point, the module that
  gets registered. The area is named for it, here `motd`. `%AREA` tells
  System::InvAndConf which config units it has and where they run among
  the built-in ones, and `%SECTIONS` which parts an agent reports. Both
  are plain hashes, so they can be read without running anything.
  `@PARTS` lists the inventory parts. It has no `collect` of its own,
  as it inherits that of System::InvAndConf::Area, which hands them to
  `collect_parts`, so they are collected and skipped as in every other
  area.

- lib/System/InvAndConf/Motd/Inventory/Message.pm :: The one inventory
  part. It reads the motd and returns its path, text, line count, and
  SHA-256. With no motd, or on an OS other than Linux or FreeBSD, it
  returns undef rather than an empty hash. That is what marks
  `motd.message` as skipped, so a host without a motd isn't mistaken
  for one with an empty motd.

- lib/System/InvAndConf/Motd/Config.pm :: The one config unit, which
  sets the motd. Like every unit it has four methods:
  - `check_config` rejects a bad config before anything else runs.
  - `facts` reads the host.
  - `plan` works out the steps without changing anything.
  - `apply` does them.

  Planning apart from applying is what gives dry runs, and lets an
  edit fail if the file changed after it was planned. The step itself
  comes from `System::InvAndConf::Steps::file_step`, and on FreeBSD is
  followed by `service motd restart`, so the change shows without a
  reboot.

- t/area.t :: Checks the area, part, and unit are shaped as
  System::InvAndConf expects, using System::InvAndConf::Test. Then it
  reads a made-up motd from a temp dir, and checks registering places
  the unit after `users`, which it needs.

- t/plan.t :: Checks plans. Most are dry runs from made-up facts, so
  they pass on any host without root. The last plans and applies a
  real change under a temp dir, and reads the result back.

The tests point System::InvAndConf at a temp dir by setting
`$System::InvAndConf::Util::ROOT`, which is put in front of every path
read or written. That is what lets them read and write `/etc/motd`
without touching the real one.

### Trying it

To run its tests against this checkout:

```
cd example/System-InvAndConf-Motd
prove -I../../lib -Ilib t/
```

Installing an area does nothing on its own. It has to be registered
first, by name as below or with every other installed area via
`register_installed`, so what a host collects and changes never shifts
just because a distro got installed.

```perl
use System::InvAndConf;

System::InvAndConf->register_area('System::InvAndConf::Motd');

my $report = System::InvAndConf->collect( want => ['motd'] );
# $report->{motd}{message} :: { path => '/etc/motd', lines => 2, sha256 => '...', text => "..." }

# dry_run lists the steps in not_run, changing nothing, and needs no root
my $plan = System::InvAndConf->plan(
    config  => { motd => { text => "Authorized use only.\n" } },
    dry_run => 1,
);
```

As a distro of its own it builds and installs as any other:

```
perl Makefile.PL
make
make test
make install
```
