# Testing

Tests have to run on any host, as any user, without touching the host.
Three things make that possible: a fake root for files, replacing
commands, and planning from made-up facts.

## Running them

```
perl Makefile.PL
make test
```

or, from a checkout:

```
prove -Ilib -r t/
```

Tests live under `t/`, one dir per area, with shared fixtures in
`t/data/`. `Makefile.PL` runs `t/*.t` and `t/*/*.t`.

## A fake root

`$System::InvAndConf::Util::ROOT` is put in front of the paths given to
`root_path`, `read_root`, and `read_raw` in `System::InvAndConf::Util`,
and of every path a file step writes. `read_text` reads a path as
given. Point it at a temp dir and the code reads and writes there
instead of the real `/`:

```perl
my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;

make_path( $root . '/etc' );
write_file( $root . '/etc/motd', "Authorized use only.\n" );

my $message = System::InvAndConf::Motd::Inventory::Message->collect( os => 'linux' );
```

Some test dirs, such as `t/time`, have a `lib_fixtures.pl` with `fixture`, which reads
a file from `t/data`, and `fake_root`, which builds a temp root from a
hash of paths to contents:

```perl
local $System::InvAndConf::Util::ROOT = fake_root(
    {
        '/etc/chrony/chrony.conf' => fixture('chrony.conf'),
        '/etc/localtime'          => 'TZif old',
    }
);
```

Backends that would ask the real system something no file can fake,
such as `systemd-detect-virt`, skip it while `$ROOT` is set.

## Replacing commands

Code calls the helpers in `System::InvAndConf::Util` fully qualified,
so a test can swap one out for the length of a block.
`fake_commands` of `System::InvAndConf::Test` builds the stand-in for
`run_command_status`, which `run_command` calls too, from a table of
command lines:

```perl
use System::InvAndConf::Test qw(fake_commands);

local *System::InvAndConf::Util::run_command_status
    = fake_commands( { 'sysctl -e machdep.mitigations' => $sysctl_output } );
my $items = System::InvAndConf::CPU::Inventory::CPUVulnerabilities->collect( os => 'freebsd' );
```

A command not in the table gets undef and an exit of -1, which means
"not installed", so the test also shows what happens when a tool is
missing. An answer may be an array ref of the output and exit, for a
command that exits non-zero, and `ran => \@ran` records each command
line run. `find_in_path` can be replaced the same way, by hand, to
pretend a tool is or isn't there.

When applying, swap out `System::InvAndConf::Steps::run_step` to
record the commands instead of running them, and let file steps run for
real under a fake root:

```perl
my @ran;
local *System::InvAndConf::Steps::run_step = sub { push( @ran, join( ' ', @{ $_[0]{command} } ) ); return ( 0, '' ) };

my $applied = System::InvAndConf::Time::Config->apply($plan);
is_deeply( \@ran, ['systemctl restart chrony.service'], 'restarted' );
```

`Steps::apply` also takes a `run` option that does the same without
replacing anything.

## Pass the OS

Give `os`, and `family` where it matters, on every call. A test that
relies on `$OSNAME` passes on one OS and fails on the other:

```perl
my $M = 'System::InvAndConf::Motd::Inventory::Message';
is( $M->collect( os => 'linux' ), undef, 'no motd' );
is( $M->collect( os => 'freebsd' ), undef, 'no motd.template' );
is( $M->collect( os => 'solaris' ), undef, 'an OS with no motd known' );
```

## Planning from made-up facts

A unit's `plan` takes `facts`, which skips calling `facts` on the host.
That makes plan tests quick and independent of the host. Use `dry_run`,
so root isn't needed:

```perl
my $facts = { os => 'linux', root => 0, path => '/etc/motd', text => "Welcome.\n" };
my $plan  = $C->plan( config => { text => "Hi.\n" }, facts => $facts, dry_run => 1 );
is( $plan->{not_run}[0]{name}, 'edit', 'edits the motd' );
```

For a real apply under a fake root, set `root => 1` in the facts, as
`start_plan` refuses a real run without it:

```perl
local $System::InvAndConf::Util::ROOT = $root;
my $facts = { %{ $C->facts( os => 'linux' ) }, root => 1 };
my $plan  = $C->plan( config => { text => "Hi.\n" }, facts => $facts );
ok( $C->apply($plan)->{ok}, 'applied' );
```

Also check that a real run without root dies:

```perl
ok( !eval { $C->plan( config => $config, facts => { %{$facts}, root => 0 } ); 1 }, 'not root dies' );
```

## Shape checks

`System::InvAndConf::Test` checks that modules and plans have the shape
everything else expects. Each `_ok` is a test, and each `_problems`
returns the list of what's wrong, for use outside tests.

- area_ok :: The entry point loads, registers cleanly (without actually
  registering it), has `collect`, every section is one of its parts,
  and its parts and units pass the checks below.
- part_ok :: The module loads and has `collect`. If it has backends,
  each loads, and its POD's `Backends` section lists exactly those.
- unit_ok :: It has `facts`, `check_config`, `plan`, and `apply`, and
  `check_config` doesn't die on an empty config, and reads the config
  it is given, which one written as a function, without the class
  first, would not.
- plan_ok :: The plan has `dry_run`, `steps`, `not_run`, and `skipped`,
  a dry run has no `steps`, every step is well formed, no step needs a
  group that only comes after it, and every skipped entry has `kind`,
  `name`, and `why`.
- section_ok :: Rows are what their section says: each is a hash, has
  nothing but its `fields`, `raw`, and what it names in `unreported`,
  and no field holds a list or hash its type can't. So a field a part
  gives but its section lacks is found here, not by what stores the
  rows dropping it.
- report_ok :: The same for every section of a whole report, those
  inside OSLVMs too.

```perl
use System::InvAndConf::Test qw(area_ok part_ok unit_ok plan_ok section_ok);

area_ok('System::InvAndConf::Motd');
plan_ok( $plan, 'a dry run changing the motd' );

System::InvAndConf->register_area('System::InvAndConf::Motd');
section_ok( 'motd_message', $message );
```

`t/live.t` collects the host it runs on and checks the report with
`report_ok`. It reads the real system, so it only runs when asked:

```
SYSTEM_INVANDCONF_LIVE=1 prove -Ilib t/live.t
```

Run it on each OS after changing what a part gives, as fixtures only
have what was thought of.

## Fixtures

Fixtures in `t/data` are real output, saved from a real host, named
for the tool and its args, such as `chronyc-tracking-n.txt` or
`arp-ip-neigh.json`. When adding one:

- Run the command the code runs, with the same args, and save the
  output as is.
- Strip serials, MACs, keys, and anything else that identifies the
  host, but keep the format exact, spacing included.
- Use example names: `example.com` for hosts and domains, and generic
  usernames such as `jdoe`.
- Keep several variants where a tool's output changed between versions,
  such as `dmidecode-38.txt` and `dmidecode-39.txt`.
