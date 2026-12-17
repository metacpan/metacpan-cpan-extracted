# Writing an area

An area from another distro is collected, planned, and applied along
with the built-in ones once it is registered. This page walks through
building one. A complete small one is in
[example/System-InvAndConf-Motd](../example/System-InvAndConf-Motd),
and most of the code below is taken from it. The snippets for backends,
`%SYSTEM`, late parts, and OSLVMs are sketches of what it does not need.

## Layout

```
System-InvAndConf-Motd/
  Makefile.PL
  lib/System/InvAndConf/Motd.pm                     the entry point
  lib/System/InvAndConf/Motd/Inventory/Message.pm   a part
  lib/System/InvAndConf/Motd/Config.pm              a config unit
  t/
```

The names matter:

- Entry point :: `System::InvAndConf::NAME`, directly under
  System::InvAndConf. `register_installed` only looks there.
- Distro :: `System-InvAndConf-NAME`, so it turns up when searching CPAN
  for System::InvAndConf.
- Parts and units :: Under the entry point, as `NAME::Inventory::*` and
  `NAME::Config`, the same as the built-in areas.

## The entry point

```perl
package System::InvAndConf::Motd;

use parent qw(System::InvAndConf::Area);

our %AREA = (
    configs => [
        { key => 'motd', module => 'System::InvAndConf::Motd::Config', needs => ['users'] },
    ],
);

our %SECTIONS = ( motd_message => { path => 'motd.message', key => ['path'] } );

our @PARTS = (
    { key => 'message', module => 'System::InvAndConf::Motd::Inventory::Message' },
);
```

`%AREA` must be declared with `our`, on the same line as it, alone or
with others, as in `our ( %AREA, %SECTIONS );`. That is how
`register_installed` finds areas without loading every module under
System::InvAndConf. It is a plain hash so it can be read and checked
before anything else is run.

The area is named for its module, the last part of it, lower cased, so
`System::InvAndConf::Motd` is `motd`. That is its key in the report,
`$report->{motd}`, and the start of its paths, `motd.message`. It must
be letters and digits, starting with a letter, and not already an
area's. `%AREA` may be empty, but must be there. It has...

- after, before :: Areas it is collected after or before. Only matters
  if a part looks at another area's results via `collected`.
  Default :: after all the others
- configs :: Its config units, each a hash of `key`, `module`, and
  optionally `needs`, `after`, and `before`, array refs of unit keys.
  The key is also the key of the config the unit is given. `needs`
  places the unit after those units and makes it depend on them, so it
  is not applied if one of them failed. `after` and `before` only place
  it. Units are put in order by these across every area, so it doesn't
  matter which area is registered first. Registering refuses any other
  field, and units that can't all be placed, as each would wait on
  another.

`%SECTIONS` is what an agent such as DangerNoodle's reports, each
section by name, as the built-in areas give theirs.

- Name :: `AREA_` and more, here `motd_message`, so it can't be one of
  another area's. Registering refuses one that is, or that isn't named
  for the area.
- path :: Where its rows are in the report, a list, or a hash for one
  row. Required, as it is how they are found.
- key :: The fields that tell rows apart, so a changed row is seen as
  changed, not as one removed and another added. One of them may be a
  list of alternatives, the first the row has being used. An empty list
  is for a section of only ever one row.
- find :: Up to 16 fields a row may be searched by, such as a serial
  or address.
- fields :: The fields and their types, for a table of its own in what
  stores them.
- unreported :: What its rows also have that is not a field, so is not
  reported, such as a PID another part uses. See `Sections` in the
  System::InvAndConf POD for the rest.

Names in `after`, `before`, and `needs` that aren't registered are
ignored, so an area or unit can place itself relative to one that may
not be installed.

`@PARTS` lists the parts in the order they are collected, each a hash
of...

- key :: Where it goes in the area's tree, and the end of its path,
  here `motd.message`. Letters, digits, and `_`.
- keys :: In place of `key`, for a module that returns several at once,
  each put in the tree and skipped by its own path.
- module :: The module that collects it, loaded only when it is wanted.
- method :: What of the module is called. Default :: `collect`
- oslvm :: A code ref saying how it reaches a jail or container, used
  over the module's `oslvm_options`. See
  [Reading inside jails and containers](#reading-inside-jails-and-containers).

Registering refuses an entry with any other field, or without a module,
so a typo such as `methd` is caught then rather than when collecting.

`collect` must exist, as it's what `System::InvAndConf->collect` calls.
With System::InvAndConf::Area as its parent, the entry point inherits
one that hands `@PARTS` to `collect_parts` under the area's key, so
parts are collected, skipped, and given options the same way as
everywhere else. An area that needs to do more overrides it and calls
the inherited one:

```perl
sub collect {
    my ( $class, %opts ) = @_;
    return undef if in_container(%opts);
    return $class->SUPER::collect(%opts);
}
```

An area with no parts, building its tree itself, writes its own
`collect` and doesn't need the parent. `area_ok` flags one that
inherits `collect` with no `@PARTS`, as it would always be empty.

## A part

```perl
package System::InvAndConf::Motd::Inventory::Message;

our %PATHS = ( linux => '/etc/motd', freebsd => '/etc/motd.template' );

sub collect {
    my ( $class, %opts ) = @_;

    my $path = $PATHS{ $opts{os} // $OSNAME };
    return undef if !defined($path);
    my $text = System::InvAndConf::Util::read_raw($path);
    return undef if !defined($text);

    return { path => $path, text => $text, ... };
}
```

A part's `collect` is called as a class method with every option the
area got, its own options on top, and `collected`, the report so far.

- Return undef when there is nothing to go by. The path is then marked
  skipped, which is different from empty.
- Die when a source that is there fails. The error is recorded under the
  path, and collecting carries on.
- Return a hash ref for one row, or an array ref for a list of rows.
- Read files via `System::InvAndConf::Util` (`read_text`, `read_raw`,
  `root_path`), and run tools via `run_command`, called fully
  qualified. That is what lets tests point it at a fake tree or replace
  a command.

### A part with backends

Whether a part gets backends goes by what Linux and FreeBSD share:

- Backends :: They share nothing but what is returned, and each is a
  block of its own, some 15 lines or more. `CPU::Inventory::Power`
  reads sysfs on one and sysctls on the other, so has them.
- One branch in `collect` :: Most is shared, and one OS adds or swaps a
  small piece, or both are only a few lines. `Boot::Inventory::Loader`
  reads the EFI entries on both, then FreeBSD sets two values and
  returns.
- Neither :: The code is the same on both, as for
  `Memory::Inventory::Memory`, which only runs dmidecode, or the part
  is of one OS, which returns undef on the other, so is skipped there,
  not reported as having none.

For one with backends, make the part a type and split it:

```perl
package System::InvAndConf::Poudriere::Inventory::Jails;
use parent 'System::InvAndConf::Type';
1;

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Poudriere::Inventory::Jails::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Poudriere::Inventory::Jails::backends::Linux>
```

```
Poudriere/Inventory/Jails.pm
Poudriere/Inventory/Jails/backends/FreeBSD.pm
Poudriere/Inventory/Jails/backends/Linux.pm
Poudriere/Inventory/Jails/backends/Linux/Debian.pm   only if Debian differs
```

`Type->collect` picks the most specific backend there is and calls its
`collect`. A type with no backend for the OS returns undef, so a type
only for Linux needs no FreeBSD backend and is skipped there. The
distro part, such as `Debian`, is the family's `backend` in `@FAMILIES`
of System::InvAndConf::OSRelease. A distro backend should subclass the OS one and override
only what differs. To pick by something other than distro, such as the
init system, override `backend_variant`.

The part's POD needs a `=head2 Backends` section linking each backend,
and only those. `part_ok` checks this, so the docs always say what the
part runs on.

The same goes for a part of a built-in area: a distro can add a backend
for it just by putting the module at the right name.

### Adding to the system row

`system` is the one row a host has. An area with something that is one
per host, such as a total, adds it there with `%SYSTEM` in its entry
point, instead of a section of its own:

```perl
our %SYSTEM = (
    'motd.message' => {
        lines => [ motd_lines => 'bigint' ],
    },
);
```

Each path is a hash in the area's tree, and each of its keys named
becomes that field of `system`, of that type. A field `system` already
has is refused.

### Late parts

A part that can only be worked out from the whole report, the host and
its jails and containers together, goes in `@LATE_PARTS` instead of
`@PARTS`:

```perl
our @LATE_PARTS = (
    { key => 'orphans', module => 'System::InvAndConf::Motd::Inventory::Orphans' },
);
```

Late parts are collected last, after every area and inside the jails
and containers, and are given the finished report as `collected`. They
are otherwise parts: what one returns goes in the area's tree under its
key, returning undef or dying skips its path, and it is wanted and
given options the same way. One may also add a field to rows another
part gave, on the host or under `oslvm`, and should say so in its POD.
See `Late parts` in the System::InvAndConf POD.

### Reading inside jails and containers

`collect( oslvms => [...] )` also collects inside each jail and
container, into a tree of the same shape under `oslvm`. A part is only
read there if its module says how it reaches one:

```perl
sub oslvm_options {
    my ( $class, $oslvm ) = @_;

    return undef if !$oslvm->{running} || $oslvm->{kind} ne 'jail';
    return { root => $oslvm->{path} };
}
```

It is given a row of `virtualization.oslvms` and returns the options to
call `collect` with, or undef for one it can't read. An area without
parts has it in its entry point. See `OSLVMs` in the System::InvAndConf
POD.

## A config unit

A unit has four methods. `System::InvAndConf->plan` and `apply` call
them, and `Steps::start_plan` ties the first three together.

```perl
package System::InvAndConf::Motd::Config;

sub check_config {
    my ( $class, $config ) = @_;
    return ('it is not a hash') if ref($config) ne 'HASH';
    my @errors = System::InvAndConf::Util::unknown_keys( $config, undef, 'text' );
    ...
    return @errors;
}

sub facts {
    my ( $class, %opts ) = @_;
    return { os => ..., root => ( $EUID == 0 ? 1 : 0 ), path => ..., text => ... };
}

sub plan {
    my ( $class, %opts ) = @_;

    my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'motd', %opts );
    ...
    System::InvAndConf::Steps::add_steps( $plan, @steps );
    return $plan;
}

sub apply {
    my ( $class, $plan, %opts ) = @_;
    return System::InvAndConf::Steps::apply( $plan, %opts );
}
```

- check_config :: Returns a list of what is wrong with the config. It
  must never die, even on an empty or missing config, since nothing has
  been checked yet when it runs. Use `unknown_keys` so its errors read
  like the built-in units'.
- facts :: Reads what planning needs, and nothing else. It must include
  `root`, as `start_plan` refuses a real run without it. Keep every read
  of the host in here, so `plan` can be tested with made-up facts.
- plan :: Starts with `start_plan`, works out the steps from the config
  and facts, and adds them with `add_steps`. Use `file_step` for files
  that should hold some text. Use `skip` with `fail` set for what the
  config asks that can't be done here.
- apply :: Hands the plan to `Steps::apply`, so steps run and fail the
  same way as in every other unit.

Mark what the unit writes the way the built-in units do, so it can be
told apart from what was there before and follows the tool name if it
is changed. These are in `System::InvAndConf::Util`:

- tool_name :: The name to put in the names of files the unit owns and
  in marker lines, `dangernoodle` by default.
- managed_header :: The first line of a file the unit writes whole,
  given what starts a comment, such as `#`.
- block_marks :: The lines around a block the unit writes into a file
  it shares with others, given what the block holds.

Put steps that build on each other in a `group`, and give a step that
must only run if they worked a `needs` of that group, such as a restart
after a config write. See [plan-and-apply.md](plan-and-apply.md).

If the unit needs another's results, it gets them in `planned`, the
plans of the units before it. It must not change them.

## Registering

Nothing is registered by installing the distro. The caller does it:

```perl
use System::InvAndConf;

System::InvAndConf->register_area('System::InvAndConf::Motd');
# or every area installed
my $found = System::InvAndConf->register_installed;
# { registered => [ 'System::InvAndConf::Motd' ], errors => {} }
```

`register_area` checks `%AREA` and dies, changing nothing, if it isn't
valid, its key or a unit's key is taken, or its placing can't be met.
Registering the same module twice does nothing.

`register_installed` registers areas after any others found that they
name in `after`, so the order works out whatever order they're found
in. One that fails to load or register is left out and listed in
`errors`, and the rest are still registered.

Afterwards, `System::InvAndConf->areas` and `config_units` list it with
the rest.

## Testing it

```perl
use System::InvAndConf::Test qw(area_ok part_ok unit_ok plan_ok section_ok);

area_ok('System::InvAndConf::Motd');    # also checks its parts and units
section_ok( 'motd_message', $message );    # once registered: the rows are what the section says
plan_ok( System::InvAndConf::Motd::Config->plan( config => $config, facts => $facts, dry_run => 1 ) );
```

To check something `area_ok` doesn't, `System::InvAndConf::Area::declaration`
returns what the area declares, its `%AREA`, `%SECTIONS`, `@PARTS`,
`@LATE_PARTS`, and `%SYSTEM`, as System::InvAndConf reads them.

See [testing.md](testing.md).
