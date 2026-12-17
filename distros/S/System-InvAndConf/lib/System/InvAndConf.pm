package System::InvAndConf;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use Digest::SHA              qw(sha256_hex);
use File::Slurp              qw(read_file);
use List::Util               qw(min);
use System::InvAndConf::Area qw();
use System::InvAndConf::Type qw();
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf - inventory and configuration of Linux and FreeBSD systems

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The areas, in the order they are collected, each a key of the report
# holding what its entry point's collect returns. Order matters only
# where a part looks at another area, such as RAID at pci, or firmware
# at host, storage, and bmc. Areas from other distros are added by
# register_area.
our @AREAS = (
	[ host           => 'System::InvAndConf::Host' ],
	[ cpu            => 'System::InvAndConf::CPU' ],
	[ memory         => 'System::InvAndConf::Memory' ],
	[ pci            => 'System::InvAndConf::PCI' ],
	[ usb            => 'System::InvAndConf::USB' ],
	[ network        => 'System::InvAndConf::Network' ],
	[ storage        => 'System::InvAndConf::Storage' ],
	[ virtualization => 'System::InvAndConf::Virtualization' ],
	[ bmc            => 'System::InvAndConf::BMC' ],
	[ firmware       => 'System::InvAndConf::Firmware' ],
	[ power          => 'System::InvAndConf::Power' ],
	[ boot           => 'System::InvAndConf::Boot' ],
	[ kernel         => 'System::InvAndConf::Kernel' ],
	[ locale         => 'System::InvAndConf::Locale' ],
	[ logging        => 'System::InvAndConf::Logging' ],
	[ audit          => 'System::InvAndConf::Audit' ],
	[ packages       => 'System::InvAndConf::Packages' ],
	[ services       => 'System::InvAndConf::Services' ],
	[ shares         => 'System::InvAndConf::Shares' ],
	[ time           => 'System::InvAndConf::Time' ],
	[ tls            => 'System::InvAndConf::TLS' ],
	[ users          => 'System::InvAndConf::Users' ],
);

# Keys of the report that are not areas, so no area may be named one.
our %RESERVED_AREAS = map { $_ => 1 } qw(skipped errors warnings oslvm);

# The areas here, as opposed to those registered from other distros.
our %CORE_AREAS = map { $_->[0] => $_->[1] } @AREAS;

# The types a field of an area section may be, see Sections.
our %FIELD_TYPES = map { $_ => 1 } (
	qw(str text text_empty bigint boolean hex macaddr inet cidr wwn list list_exact hex_digest hash json),
	'double precision'
);

# Names kept for what stores a section to use for its own columns, so no
# field may be named one, see Sections.
our %STANDARD_COLUMNS
	= map { $_ => 1 } qw(id instance_id key raw present removed_at first_seen last_seen ctime mtime extra);

# The longest a section's name may be, leaving what stores it 16
# characters for a prefix and suffix of its own within the 63 a
# PostgreSQL name may be, see Sections.
our $MAX_SECTION_LENGTH = 47;

# What sections last returned, and the modules of @AREAS it was for, so
# it is only worked out again once the areas change.
my ( $sections_cache, $sections_cache_for );

# What _units last returned, and the modules of @AREAS it was for, as
# for sections.
my ( $units_cache, $units_cache_for );

# Options plan and apply take flat, so no config unit may be named one.
our %RESERVED = map { $_ => 1 } qw(config planned dry_run os family timeout on_output);

# Options that mean something different to each unit, so plan only takes
# them under a unit, and the only ones it takes there. Flags such as force
# go in the unit's config.
our @UNIT_OPTIONS = qw(target protect);

=head1 SYNOPSIS

    use System::InvAndConf;

    # everything
    my $report = System::InvAndConf->collect;
    # { host => { system => { ... } }, cpu => { packages => [ ... ], vulnerabilities => [ ... ] },
    #   storage => { block_devices => [ ... ], san => { ... }, ... }, ..., skipped => [], errors => {} }

    # only some of it, with options for an area and a part
    my $report = System::InvAndConf->collect(
        want     => [qw(cpu storage.raid storage.zfs packages)],
        storage  => { zfs => { ignore => ['zroot/iocage/**'] } },
        packages => { unfixed => 1 },
    );

    # or an area, or one part, directly
    use System::InvAndConf::CPU;
    my $cpu = System::InvAndConf::CPU->collect;
    # { packages => [ ... ], vulnerabilities => [ ... ] }

    use System::InvAndConf::CPU::Inventory::CPUs;
    my $cpus = System::InvAndConf::CPU::Inventory::CPUs->collect;

    # changes are planned first, so the steps can be checked, then applied
    my $plan = System::InvAndConf->plan(
        config => {
            zfs  => { datasets => { 'zroot/srv' => { properties => { compression => 'zstd' } } } },
            time => { timezone => 'UTC', daemon => 'chrony', allow_daemon_change => 1 },
        },
    );
    my $result = System::InvAndConf->apply($plan);

    # or one unit directly
    use System::InvAndConf::Packages::Config;
    my $plan   = System::InvAndConf::Packages::Config->plan( action => 'install', packages => ['curl'] );
    my $result = System::InvAndConf::Packages::Config->apply($plan);

    # an area from another distro, collected, planned, and applied along with the rest
    System::InvAndConf->register_area('System::InvAndConf::Poudriere');

=head1 DESCRIPTION

Collects what a system is made of and what runs on it, and sets it up,
from kernel interfaces where possible and tools only where needed.

It is split into areas, each with its own entry point that can be used
directly, and inside each, what reads from what changes:

- System::InvAndConf::AREA :: The area's entry point, collecting its
inventory, its part of the report.

- System::InvAndConf::AREA::Inventory::* :: What reads.

- System::InvAndConf::AREA::Config::* :: What changes, the area's own
C<Config> being where its changes start.

- System::InvAndConf::AREA::* :: Parsers and helpers both use.

The areas are...

- Audit :: L<System::InvAndConf::Audit>, the audit daemon, if auditing
is on, and its rules.

- BMC :: L<System::InvAndConf::BMC>, the BMC's firmware, network, and
users, and setting them up.

- Boot :: L<System::InvAndConf::Boot>, firmware, Secure Boot, the TPM,
the boot loader, and boot environments, and setting the loader up.

- CPU :: L<System::InvAndConf::CPU>, CPU packages and their flags, NUMA
nodes, power settings, whether it can host VMs, and the CPU
vulnerabilities the kernel knows of.

- Firmware :: L<System::InvAndConf::Firmware>, firmware and driver
versions of NICs, GPUs, and storage controllers, and the BIOS, BMC,
TPM, and Intel ME firmware.

- Host :: L<System::InvAndConf::Host>, the OS, SMBIOS, the FQDN,
virtualization, FRU data, the watchdog, and the slots on the board.

- Kernel :: L<System::InvAndConf::Kernel>, sysctls and kernel modules,
and setting them.

- Locale :: L<System::InvAndConf::Locale>, the default locale and the
locales there, and setting them up.

- Logging :: L<System::InvAndConf::Logging>, the syslog daemon, log
rotation, and journald, and setting up remote syslog, journald
retention, and rotation.

- Memory :: L<System::InvAndConf::Memory>, memory modules, memory
arrays, and hugepages.

- Network :: L<System::InvAndConf::Network>, interfaces, addresses,
routes, listening sockets, the ARP and NDP tables, bridge forwarding
tables, name resolution, and VPN tunnels, and setting them up.

- Packages :: L<System::InvAndConf::Packages>, packages, updates, holds,
repos, vulnerabilities, and automatic updates, the proxies the package
tools use, and changing them.

- PCI :: L<System::InvAndConf::PCI>, PCI devices, their IOMMU group,
slot, PCIe link, and SR-IOV, and the PCI hot plug slots.

- Power :: L<System::InvAndConf::Power>, the UPSes NUT or apcupsd watch.

- Services :: L<System::InvAndConf::Services>, services, listed and
changed by the same module, as its backends do both.

- Shares :: L<System::InvAndConf::Shares>, NFS exports and Samba
shares, and setting them up.

- Storage :: L<System::InvAndConf::Storage>, disks, partitions,
filesystems, pools, volumes, controllers, RAID, enclosures, SAN,
multipath, mounts, and ZFS datasets, and setting mounts and datasets up.

- Time :: L<System::InvAndConf::Time>, the timezone and NTP, and
setting them up.

- TLS :: L<System::InvAndConf::TLS>, the TLS certificates ACME clients
keep and services use.

- USB :: L<System::InvAndConf::USB>, USB devices.

- Users :: L<System::InvAndConf::Users>, local users, groups, and SSH
keys, and changing them.

- Virtualization :: L<System::InvAndConf::Virtualization>, jails,
containers, and hosted VMs and their disks.

Each part is collected by a backend for the OS, and where it differs,
the distro family, as C<TYPE::backends::$os_type::$distro>. See
L<System::InvAndConf::Type> for how the backend is picked.

=head2 DangerNoodle

DangerNoodle is the config management tool this is built for. The
Config modules mark what they write as its, with file names starting
C<dangernoodle->, marker lines such as C<# dangernoodle NAME>, and
headers saying C<Managed by DangerNoodle>, so what it manages can be
told apart from what was there before.

Another tool can set its own names in
C<$System::InvAndConf::Util::TOOL_NAME>, used in file names and markers,
and C<$System::InvAndConf::Util::TOOL_DISPLAY_NAME>, used in headers.
Set them once for a host and leave them, as what was written under the
old names is no longer seen as managed. See L<System::InvAndConf::Util>.

=head2 Report

The report is a tree. Each area is a key holding what its entry point
collects, so the SAN is C<storage.san> and the CPU vulnerabilities
C<cpu.vulnerabilities>. An area made of parts lists them in its
C<@PARTS>, see L<System::InvAndConf::Area>, and its docs say what each
part is. The others, such as C<users>, collect their tree themselves.

The same paths pick what to collect and name what was skipped, see
L</collect>.

=head2 Options by path

The options that change what is collected, by the area or part they go
under, see L</collect>. Each area's docs have the details.

- bmc ::

=over 4

- channels :: The channels to look for LAN channels in.

- timeout :: Seconds each ipmitool call may take.

=back

- firmware.devices ::

=over 4

- kernel :: The kernel release. A driver version that is only the
kernel release is reported as undef.

- timeout :: Seconds C<ipmitool mc info> may take, if C<bmc> was not
collected.

- bmc :: 0 to leave the BMC out.

=back

- kernel.sysctls :: C<globs>, more sysctls to report.

- locale ::

=over 4

- root :: A FreeBSD jail's root to read instead of the host's.

- family, systemd :: Which file holds the default on Linux.

=back

- network.listening :: C<jail> on FreeBSD or C<pid> on Linux, to list
what listens inside a jail or container.

- network.bridge_fdb :: C<skip>, globs of bridges to leave out.

- network.resolver :: C<hostname>, whose own hosts file entries are
left out.

- packages :: C<target>, C<unfixed>, C<scanners>, C<scanner_os>,
C<trivy>, and C<state_dir>, which Trivy needs. See
L<System::InvAndConf::Packages/collect>.

- services :: C<target>.

- storage.mounts :: C<target>, whose fstab to read.

- storage.zfs ::

=over 4

- ignore :: Globs of datasets to leave out.

- inherited :: If true, give inherited properties too.

=back

- time :: C<init>, the init system to check the time daemons with.

- users ::

=over 4

- target :: A jail to read the users of, see L<System::InvAndConf::Target>.

- keys :: If false, the SSH keys are not read.

=back

=head2 Config units

What L</plan> can set up, each a key of its C<config>, in the order
planned and applied, with the module doing it and its config...

- bmc :: L<System::InvAndConf::BMC::Config>.

- kernel :: L<System::InvAndConf::Kernel::Config>.

- network :: L<System::InvAndConf::Network::Config>, after kernel, so
the modules and sysctls it sets are in place first.

- dhcp_server :: L<System::InvAndConf::Network::Config::DHCPServer>,
needing network.

- zfs :: L<System::InvAndConf::Storage::Config::ZFS>, after kernel, so
a zfs module it loads is in place first.

- mounts :: L<System::InvAndConf::Storage::Config::Mounts>, needing zfs.

- boot :: L<System::InvAndConf::Boot::Config>, after kernel, as its
loader.conf edit starts from what kernel leaves.

- locale :: L<System::InvAndConf::Locale::Config>.

- logging :: L<System::InvAndConf::Logging::Config>.

- time :: L<System::InvAndConf::Time::Config>.

- users :: L<System::InvAndConf::Users::Config>, needing zfs and
mounts, for home dirs.

- services :: L<System::InvAndConf::Services::Config>, after users, as
a service may run as a user it makes.

- shares :: L<System::InvAndConf::Shares::Config>, needing zfs, mounts,
and users.

Each area gives its units in its C<%AREA>, as one from another distro
does, see L</Extending>, and they are ordered by what each goes after,
before, and needs, then by the order of their areas. A unit is not
applied if one it needs failed. One it only goes after failing does not
stop it.

Each unit's module has...

- facts :: A class method taking the same options as its C<plan>, and
returning a hash ref of what planning needs to know of the system, with
C<root>, 1 if running as root.

- check_config :: A class method taking a config and returning what is
wrong with it, as a list of strings, empty if nothing. It must not die,
even on an empty or missing config.

- plan :: A class method taking C<config>, C<dry_run>, C<planned>, see
L</plan>, C<facts>, from its C<facts> if not given, and its own
options, and returning a hash ref, its plan, as
L<System::InvAndConf::Steps> says. Dies if it can not be planned.
Its flags, such as C<force> and those starting
C<allow_>, are read from its config, not taken as options.

- apply :: A class method taking a plan from its C<plan>, C<timeout>,
C<on_output>, and its own options, and returning a hash ref with C<ok>,
1 if all of it was done, as from L<System::InvAndConf::Steps/apply>.

=head2 Actions

L<System::InvAndConf::Packages::Config>,
L<System::InvAndConf::Packages::Config::Repos>, and
L<System::InvAndConf::Services> are not units. Their plans take an
action, such as install, add, or restart, and what to do it to, rather
than a config saying how things should be, so there is nothing to
compare to the system on a later run. Each run does what was asked, so
they are for one-off jobs, such as an upgrade, where a unit is for
keeping a system as its config says.

Their plans are made and applied as a unit's are, with C<steps>,
C<not_run>, and C<skipped>, run via L<System::InvAndConf::Steps/apply>,
except...

- The C<skipped> of Packages::Config and Packages::Config::Repos has
only C<name> and C<why>, as nothing they skip fails them, such as a
package already installed. That of Services also has C<fail>, 1 for
what could not be done, such as a service not found to start, which
fails it, and 0 for what is already so, such as one already running.

- A dry run of Packages::Config still runs install, remove, and upgrade,
via the package manager's own dry run, such as C<apt-get -s>, so it
says what would be pulled in. Only a refresh, hold, or unhold, having
no dry run, is left in C<not_run>.

Services and their resource limits are set up from a config by the
services unit, L<System::InvAndConf::Services::Config>, using the plans
of L<System::InvAndConf::Services>.

=head2 Extending

A distro adding an area, such as System::InvAndConf::Poudriere, gives its
entry point an C<%AREA> and has it registered via L</register_area>, or
found and registered with every other installed via
L</register_installed>, see L</Finding areas>. It is then collected,
planned, and applied as the areas here are, and listed by L</areas> and
L</config_units>.

    package System::InvAndConf::Poudriere;

    use parent qw(System::InvAndConf::Area);

    our %AREA = (
        configs => [
            { key => 'poudriere', module => 'System::InvAndConf::Poudriere::Config', needs => ['zfs'], before => ['services'] },
        ],
    );

    our %SECTIONS = ( poudriere_jails => { path => 'poudriere.jails', key => ['name'] } );

    our @PARTS = (
        { key => 'jails', module => 'System::InvAndConf::Poudriere::Inventory::Jails' },
        { key => 'ports', module => 'System::InvAndConf::Poudriere::Inventory::Ports' },
    );

The area is named for its module, the last part of it, lower cased, so
System::InvAndConf::Poudriere is C<poudriere>, its key in the report and
the start of its paths. That must be letters and digits, starting with a
letter, not C<skipped>, C<errors>, C<warnings>, or C<oslvm>, and not the
name of an area already there. So an area can not be named something
else than its module, and two can not share a name.

C<%AREA> may be empty, but must be there, as it is what tells an area
from a helper, see L</Finding areas>. It has...

- after, before :: Array refs of the areas it is collected after or
before. Default :: after all the others

- configs :: Array ref of its config units, each a hash ref of...

=over 4

- key :: The unit's key, also the key of the config it is given.

- module :: Its module, see L</Config units>.

- needs :: Array ref of the units it needs. It is planned and applied
after them, and is not applied if one of them failed or could not be
planned.

- after, before :: Array refs of the units it is only planned and
applied after or before. It is still applied if one of them failed.

=back

Units are ordered by these across every area, so the order areas are
registered in does not matter for them. Where these leave a choice,
units go in the order of their areas, then as each area lists them.

Its parts go in C<@PARTS>, each as L<System::InvAndConf::Area/part_entry>
takes. A bad entry there, or in C<@LATE_PARTS>, is refused when it is
registered. With L<System::InvAndConf::Area> as its parent, it inherits
a C<collect> that collects them. One that needs to do more overrides
C<collect>, calling that one via C<SUPER::collect>, and one not made of
parts has its own.

Its inventory sections go in C<%SECTIONS>, as those of the areas here
do, see L</Sections>, each named for the area, C<AREA_> and more, such
as C<poudriere_jails>, and with a C<path> of the area. So none can be
one of another area's, which is checked when it is registered.

Names in C<after>, C<before>, and C<needs> that are not registered are
left out, so an area or unit can be placed by one that may not be
installed.

The units here make their plans with
L<System::InvAndConf::Steps/start_plan>, L<System::InvAndConf::Steps/add_steps>,
and L<System::InvAndConf::Steps/skip>, and have their C<apply> hand the plan to
L<System::InvAndConf::Steps/apply>. The one exception is
L<System::InvAndConf::Users::Config>, which starts its plan itself, as
it checks its config, gets its facts, and checks for root its own way,
but still uses add_steps and skip. A unit from another distro should
too, its steps saying what a failure stops via their C<group> and
C<needs>, so all are planned, run, and fail the same way. Its
C<check_config> can say which keys are not known via
L<System::InvAndConf::Util/unknown_keys>, so its errors read as theirs
do.

    sub plan {
        my ( $class, %opts ) = @_;

        my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'poudriere', %opts );
        my @steps;
        # ... work out @steps from $opts{config} and $facts, noting what can
        # not be done via System::InvAndConf::Steps::skip( $plan, ... )
        System::InvAndConf::Steps::add_steps( $plan, @steps );

        return $plan;
    }

    sub apply {
        my ( $class, $plan, %opts ) = @_;
        return System::InvAndConf::Steps::apply( $plan, %opts );
    }

Its tests can check it is all as expected via L<System::InvAndConf::Test>,
C<area_ok> checking its parts and units too, and its parts' backends
against their POD.

    use System::InvAndConf::Test qw(area_ok plan_ok);

    area_ok('System::InvAndConf::Poudriere');
    plan_ok( System::InvAndConf::Poudriere::Config->plan( config => $config, facts => $facts ) );

=head2 Sections

What an area's inventory holds, so what stores it, such as DangerNoodle,
can give each section a table of its own. Every area gives its as
C<%SECTIONS> in its entry point, a hash of section names to
definitions, such as C<cpus>. Those of an area from another distro are
named for it, see L</Extending>. L</sections> lists them all. A
definition has...

- fields :: Hash ref of its field names to types, C<str>, C<text>,
C<text_empty>, C<bigint>, C<boolean>, C<double precision>, C<hex>,
C<hex_digest>, C<macaddr>, C<inet>, C<cidr>, C<wwn>, C<list>,
C<list_exact>, C<hash>, or C<json>, as DangerNoodle cleans them. A field
renamed may instead be a hash ref of C<type> and C<was>, its old name,
so it is told from one dropped and another added. Without it a section
has no table of its own. A field may not be named C<id>,
C<instance_id>, C<key>, C<raw>, C<present>, C<removed_at>,
C<first_seen>, C<last_seen>, C<ctime>, C<mtime>, or C<extra>, kept for
what stores the section. Default :: none

- unreported :: Array ref of what its rows also have that is not a
field, so not reported, such as a PID, there for another part to use,
or a state that never stays the same. Default :: none

- path :: The path in the report of its rows, as is, under the area's
own key, a list, such as C<pci.devices>, or a hash, as the one row,
such as C<audit>. A field that is an array there is its items joined by
a comma. An agent reports such a section without knowing of it. Every
section here has one, and one of an area from another distro must.
Default :: none

- key :: How a row is told from another, so a changed row is told from
one removed and another added, an array ref of the fields whose values
make its key, see L</row_key>. One of them may instead be an array ref of
alternatives, the first the row has being used, such as
C<[ [qw(wwn serial name)] ]> for a disk, each a field, or an array ref of
fields used together. An empty one is for a section of only ever one
row. Not for a C<single> section.

- key_lc :: 1 if the key is lower cased, for rows told apart by what is
not case sensitive, such as a MAC. Default :: 0

- single :: 1 for a section of one row a host, such as C<system>. Its
C<path> is a hash, the row.

- find :: Array ref of up to 16 fields a row may be searched for by,
such as a serial or address, a C<list> field by each item.
Default :: none

- index :: Array ref of what its rows are often looked up by, beyond
C<find>, each a field, or an array ref of fields looked up together,
such as C<name>, so what stores them can index it. Default :: none

- volatile :: Array ref of the fields that change on their own, such as a
signal, so a change to only them is not a change to the row.
Default :: none

- transient :: 1 for a section whose rows come and go on their own,
such as an ARP table or the networks seen around, so a change to it says
nothing of the host having been changed. Default :: 0

- history :: Hash ref of how its history is kept. Only with C<fields>.

=over 4

- mode :: C<full>, every change, C<presence>, only rows appearing and
disappearing, or C<none>, no history. Default :: full

- ignore :: Array ref of fields whose changes alone make no history.

- track :: Array ref of the only fields whose changes make history,
along with rows appearing and disappearing. Not with C<ignore>.

- keep_days :: How many days of history are kept.

=back


- max :: The most rows a report may have. Default :: 4096

- oslvm :: For a section also holding the rows inside OSLVMs, told apart
by their C<oslvm>, a hash ref of C<skipped_list>, the report list of
the OSLVMs whose rows were not read, and C<max>, as C<max> for those
rows. Default :: none

- partial :: For a section whose rows are read from several places, one
of which may fail while the rest are read, a hash ref of C<by>, the
field saying where a row is from, such as C<controller>, and C<path>,
where in the report the array of those not read this time is, such as
C<storage.raid.unread>. Their rows are left alone by what stores the
section, rather than read as removed. Why each was not read may be in
a hash ref at the same path with C<_errors> added, such as
C<storage.raid.unread_errors>. Default :: none

C<key>, C<find>, C<index>, C<volatile>, C<ignore> and C<track> of
C<history>, and C<by> of C<partial> may only name fields in C<fields>.

Section and field names are lowercase letters, digits, and C<_>,
starting with a letter, as they become table and column names. A
section's name, as reported, is at most 47 characters, so what stores
it has room for a prefix and suffix of its own.

=head2 OSLVMs

With C<oslvms>, L</collect> also collects inside each jail and container
of C<virtualization.oslvms>, putting them under C<oslvm> of the report,
each as C<KIND/NAME>, such as C<jail/www>, holding a tree of the same
shape as the report, with its own C<skipped> and C<errors>. So the
C<path> of a section finds its rows for the host and for each OSLVM
alike.

    my $report = System::InvAndConf->collect( oslvms => [qw(users network.listening)] );
    # { users => { ... }, network => { listening => [ ... ], ... }, ...,
    #   oslvm => { 'jail/www' => { users => { ... }, network => { listening => [ ... ] }, skipped => [], errors => {} } } }

Only what says how it reaches an OSLVM is collected there, a part, or an
area without parts, whose module has C<oslvm_options>, or a part whose
area's entry point has it, for an area whose parts are all reached the
same way. It is a class method
given the OSLVM, a row of C<virtualization.oslvms>, see
L<System::InvAndConf::Virtualization::Inventory::OSLVMs>, and returning
a hash ref of the options to collect it with, or undef for one it does
not read, such as one not running. It dies for one it reads but can not
reach, such as a container whose pid is not known, which is then
skipped there, with why. A part may instead give a code ref doing the
same, given only the OSLVM, as C<oslvm> of its entry in C<@PARTS>,
which is used over its module's, see
L<System::InvAndConf::Area/part_entry>.

    sub oslvm_options {
        my ( $class, $oslvm ) = @_;

        return undef if !$oslvm->{running} || $oslvm->{kind} ne 'jail';
        return { target => { jail => $oslvm->{name} } };
    }

What it can not read is left out of that OSLVM's tree, without being
skipped, as there is nothing there to know. An area or part that does
not load, or an area with a bad entry in its C<@PARTS>, is skipped in
every OSLVM, with why, as it can not be known if it would have reached
it. Without
C<virtualization.oslvms> there is no C<oslvm>, as nothing is known of
any. Nothing is collected there without C<oslvms>, as each part read is
a command run inside each OSLVM.

=head2 Late parts

Some of a host can only be told from all of it at once, such as which
services run a binary an upgrade replaced, which takes the processes of
the host and its jails and the services of each. An area lists such
parts in C<@LATE_PARTS> of its entry point, as it does the rest in
C<@PARTS>, see L<System::InvAndConf::Area/part_entry>.

    our @LATE_PARTS = (
        { key => 'stale_processes', module => 'System::InvAndConf::Services::Stale', method => 'inventory' },
    );

They are collected last, after every area and the OSLVMs, in the order
of the areas, each given the whole report as C<collected>, and
C<oslvms>, the paths asked for inside OSLVMs. What one returns goes in
its area's tree under its key, and it is wanted, skipped, and given
options by its path, as any part. It may also add to what is there,
such as a field of the rows of another part, or of an OSLVM's tree, and
says so in its docs. An area that was not collected has none.

=head2 System row

C<system> is the one row a host has, so it also holds what is one a
host in other areas, such as the CPU totals and the kernel's taint. An
area adds to it with C<%SYSTEM> in its entry point, a hash of paths of
its tree, each a hash there, to a hash of its keys to array refs of the
field of C<system> each becomes and its type, see L</Sections>.

    our %SYSTEM = (
        'cpu.totals' => {
            packages => [ cpu_packages => 'bigint' ],
            cores    => [ cpu_cores    => 'bigint' ],
        },
    );

L</sections> gives C<system> with those fields added to its own, and
C<from>, an array ref of each path and a hash ref of its keys to their
fields, in the order of the areas. A path that was not collected leaves
its fields undef. Whatever reports C<system> takes its row from its
C<path> and adds those, without knowing of any.

=head2 Finding areas

An area's entry point is named C<System::InvAndConf::NAME>, directly
under System::InvAndConf, such as System::InvAndConf::Poudriere, and
declares its C<%AREA> with C<our>, as above, C<%AREA> on the same line
as the C<our>, be it alone or with others, as in
C<our ( %AREA, %SECTIONS );>. Its parts
and units go under it, such as System::InvAndConf::Poudriere::Config.
Its distro is named the same, System-InvAndConf-Poudriere, so it can be
found on CPAN by searching for System::InvAndConf.

L</register_installed> looks in C<@INC> for those, reading each module
directly under System::InvAndConf and loading only those with such a line,
so the modules here, which have none, are not loaded by it. Nothing is
registered until it is called, so what is collected and changed is
never changed by a distro merely being installed.

=head2 Helpers

Code shared by every area lives in L<System::InvAndConf::Util>,
L<System::InvAndConf::OSRelease>, L<System::InvAndConf::DMIDecode>,
L<System::InvAndConf::PCIIDs>, L<System::InvAndConf::Sysfs>,
L<System::InvAndConf::Sysctl>, and L<System::InvAndConf::Type>, and
code shared by the Config modules in L<System::InvAndConf::Steps>.

It should be run as root, as SMBIOS serials, memory modules, USB
descriptors, CPUID via cpuctl, and on Linux, which processes hold
listening sockets are usually only readable by root.

=head1 METHODS

=head2 collect

Collects the areas asked for, in the order of C<@AREAS>, and returns the
report, a hash ref with a key for each area collected, see L</Report>,
plus:

- skipped :: Array ref of the paths that could not be collected, as
their source was missing or failed, such as C<memory.modules> without
dmidecode, so a caller can leave what it had for them alone instead of
treating them as empty.

- errors :: Hash ref of skipped paths to the error, for those that
failed rather than having nothing to go by.

- warnings :: Only if there are any, a hash ref of paths that were
collected to what is wrong with what was read there, such as a line of
C</etc/exports> that makes no sense.

- oslvm :: Only with C<oslvms>, see L</OSLVMs>.

Takes...

- want :: Array ref of paths to collect, such as C<storage> or
C<storage.san>, see L<System::InvAndConf::Area/wanted>. An area without
parts, such as C<users>, is collected whole for any path in it.
Default :: everything

- skip :: Array ref of paths not to collect, even if wanted, on the host
or inside OSLVMs, see L<System::InvAndConf::Area/skipped>. An area or
part left out is not in the report, nor in its C<skipped>, as it was
not tried. An area without parts can only be left out whole. The list is
also given to each area and part, so one can leave out what a path
under it names.
Default :: none

- AREA :: A hash ref of options for only that area, such as
C<< packages => { unfixed => 1 } >>. Options for one of
its parts go in it under the part, such as
C<< storage => { zfs => { ignore => ['zroot/iocage/**'] } } >>. A value
that is not a hash ref is an option for every area.

- oslvms :: Array ref of paths to also collect inside each jail and
container, see L</OSLVMs>. Default :: none

- oslvm :: Hash ref of areas to hash refs of their options when
collected inside an OSLVM, as C<AREA> is for the host, such as
C<< oslvm => { services => { vars => 0 } } >>. Default :: none

- os, family :: See L<System::InvAndConf::Type/backend>.

C<target> is not taken flat, as packages, services, users, and mounts
each mean their own by it, so collecting all of them for a jail is
rarely what is meant. It goes under the area or part, such as
C<< packages => { target => { jail => 'www' } } >> or
C<< storage => { mounts => { target => { jail => 'www' } } } >>.

Anything else is given to every area. Each is also given C<want> and
C<collected>, the report so far, so a part can use what was found before
it, as L<System::InvAndConf::Storage::Inventory::RAID> does with
C<storage.controllers> and C<pci.devices>.

Dies if the OS is not supported or C<target> is given flat.

    my $report = System::InvAndConf->collect( want => [qw(host cpu.packages cpu.totals)] );
    # { host => { system => { os => 'linux', ... } },
    #   cpu => { packages => [ ... ], totals => { packages => 1, cores => 6, threads => 12 } },
    #   skipped => [], errors => {} }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	die( 'inventory is not supported on ' . $os . "\n" ) if !defined( $System::InvAndConf::Type::OS_TYPES{$os} );
	if ( exists( $opts{target} ) ) {
		die("target must go under an area or part, such as packages => { target => ... }\n");
	}

	# the distro family is worked out once for every type collected
	local $System::InvAndConf::Type::FAMILIES_FOUND = {};

	my %shared = %opts;
	delete( @shared{qw(want oslvms oslvm)} );
	foreach my $area_entry (@AREAS) {
		my $area = $area_entry->[0];
		delete( $shared{$area} ) if ref( $shared{$area} ) eq 'HASH';
	}

	my %report = ( skipped => [], errors => {} );
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		next if !System::InvAndConf::Area::wanted( $opts{want}, $area );
		next if System::InvAndConf::Area::skipped( $opts{skip}, $area );

		my $area_opts = ref( $opts{$area} ) eq 'HASH' ? $opts{$area} : {};
		my $data      = eval {
			System::InvAndConf::Util::load_module($module);
			$module->collect( %shared, %{$area_opts}, want => $opts{want}, collected => \%report );
		};
		if ( !defined($data) ) {
			# an area of parts may have put its tree in already
			delete( $report{$area} );
			push( @{ $report{skipped} }, $area );
			if ($EVAL_ERROR) {
				( my $error = $EVAL_ERROR ) =~ s/\n+\z//;
				$report{errors}{$area} = $error;
			}
			next;
		} ## end if ( !defined($data) )
		$report{$area} = $data;
	} ## end foreach my $area_entry (@AREAS)

	if ( defined( $opts{oslvms} ) ) {
		my $trees = $class->collect_oslvms( \%report, %shared, want => $opts{oslvms}, oslvm => $opts{oslvm} );
		$report{oslvm} = $trees if defined($trees);
	}

	# The late parts, which need all of it, the OSLVMs included.
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		next if ref( $report{$area} ) ne 'HASH';
		my @late_parts = @{ System::InvAndConf::Area::declaration($module)->{late_parts} };
		next if !@late_parts;
		my $area_opts = ref( $opts{$area} ) eq 'HASH' ? $opts{$area} : {};
		System::InvAndConf::Area::collect_parts(
			$area, \@late_parts, %shared, %{$area_opts},
			want      => $opts{want},
			oslvms    => $opts{oslvms},
			collected => \%report
		);
	} ## end foreach my $area_entry (@AREAS)

	return \%report;
} ## end sub collect

=head2 collect_oslvms

Collects inside each jail and container of a report, see L</OSLVMs>, as
L</collect> does when given C<oslvms>.

- report :: The report, with C<virtualization.oslvms>.

- want :: Array ref of the paths to collect inside each, as C<want> of
L</collect>. Default :: all that can be

- oslvm :: Hash ref of areas to hash refs of their options there, as for
L</collect>. Default :: none

- Anything else :: Given to each area and part read, such as C<os>.

Returns a hash ref of each OSLVM, as C<KIND/NAME>, to its tree, or
undef if the report has no C<virtualization.oslvms>, so nothing is known
of any. An area or part wanted that does not load is in the
C<skipped> of each tree, with why in its C<errors>, see L</OSLVMs>.

    my $trees = System::InvAndConf->collect_oslvms( $report, want => [qw(users network.listening)] );
    # { 'jail/www' => { users => { users => [ ... ], groups => [ ... ] }, network => { listening => [ ... ] },
    #                   skipped => [], errors => {} },
    #   'lxc/build' => { network => { listening => [ ... ] }, skipped => [], errors => {} } }

=cut

sub collect_oslvms {
	my ( $class, $report, %opts ) = @_;

	my $oslvms = System::InvAndConf::Area::found( $report, 'virtualization.oslvms' );
	return undef if ref($oslvms) ne 'ARRAY';
	my $want   = delete( $opts{want} );
	my $inside = delete( $opts{oslvm} ) // {};

	# What is read in each OSLVM, each a hash ref of...
	#   - area :: Its area's key.
	#   - paths :: What it is skipped by there, each key of a part, or the
	#     area for one read whole, by its entry point, as it has no parts.
	#   - how :: Code ref given the OSLVM, returning the options to read it
	#     there with, or undef if it does not reach it.
	#   - part :: For a part, its entry in the area's @PARTS, as given.
	#   - error :: In place of how, why it could not be loaded, so it is
	#     skipped in each OSLVM rather than left out unsaid, as it can not
	#     be known if it would have reached it.
	my @readers;
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		next if !System::InvAndConf::Area::wanted( $want, $area );
		next if System::InvAndConf::Area::skipped( $opts{skip}, $area );
		# its parts, as given and as from part_entry, a bad entry failing
		# the whole area, as when collecting the host
		my ( $parts, $entries );
		my $loaded = eval {
			$parts   = System::InvAndConf::Area::declaration($module)->{parts};
			$entries = [ map { System::InvAndConf::Area::part_entry($_) } @{$parts} ];
			1;
		};
		if ( !$loaded ) {
			( my $error = $EVAL_ERROR ) =~ s/\n+\z//;
			push( @readers, { area => $area, paths => [$area], error => $error } );
			next;
		}
		if ( !@{$parts} && $module->can('oslvm_options') ) {
			push( @readers, { area => $area, paths => [$area], how => sub { return $module->oslvm_options(@_) } } );
		}
		foreach my $index ( 0 .. $#{$parts} ) {
			my $entry = $entries->[$index];
			my @paths = map { $area . '.' . $_ } @{ $entry->{keys} };
			if ( !eval { System::InvAndConf::Util::load_module( $entry->{module} ) } ) {
				( my $error = $EVAL_ERROR ) =~ s/\n+\z//;
				push( @readers, { area => $area, paths => \@paths, error => $error } );
				next;
			}
			# as its entry says, else its module, else its area
			my ($says_how) = grep { $_->can('oslvm_options') } ( $entry->{module}, $module );
			my $how = $entry->{oslvm} // ( defined($says_how) ? sub { return $says_how->oslvm_options(@_) } : undef );
			push( @readers, { area => $area, paths => \@paths, how => $how, part => $parts->[$index] } )
				if defined($how);
		} ## end foreach my $index ( 0 .. $#{$parts} )
	} ## end foreach my $area_entry (@AREAS)

	my %module_of = map { $_->[0] => $_->[1] } @AREAS;
	my %trees;
	foreach my $oslvm ( @{$oslvms} ) {
		next if !defined( $oslvm->{name} ) || !defined( $oslvm->{kind} );
		my %tree = ( skipped => [], errors => {} );
		$trees{ $oslvm->{kind} . '/' . $oslvm->{name} } = \%tree;
		foreach my $reader (@readers) {
			my ( $area, $part ) = @{$reader}{qw(area part)};
			my @paths = grep { !System::InvAndConf::Area::skipped( $opts{skip}, $_ ) } @{ $reader->{paths} };
			next if !grep { System::InvAndConf::Area::wanted( $want, $_ ) } @paths;
			if ( defined( $reader->{error} ) ) {
				push( @{ $tree{skipped} }, @paths );
				$tree{errors}{$_} = $reader->{error} foreach @paths;
				next;
			}

			my $reach = eval { $reader->{how}->($oslvm) };
			my $data;
			if ( defined($reach) && defined($part) ) {
				System::InvAndConf::Area::collect_parts(
					$area, [$part], %opts, %{ ref( $inside->{$area} ) eq 'HASH' ? $inside->{$area} : {} },
					%{$reach},
					want      => $want,
					collected => \%tree
				);
				next;
			}
			if ( defined($reach) ) {
				$data = eval {
					$module_of{$area}->collect(
						%opts, %{ ref( $inside->{$area} ) eq 'HASH' ? $inside->{$area} : {} },
						%{$reach},
						want      => $want,
						collected => \%tree
					);
				};
				if ( defined($data) ) {
					$tree{$area} = $data;
					next;
				}
			} ## end if ( defined($reach) )
			# Not read there, so nothing to know, unless saying how or
			# reading it died or gave nothing.
			( my $error = $EVAL_ERROR ) =~ s/\n+\z//;
			next if !defined($reach) && $error eq '';
			push( @{ $tree{skipped} }, @paths );
			if ( $error ne '' ) {
				$tree{errors}{$_} = $error foreach @paths;
			}
		} ## end foreach my $reader (@readers)
	} ## end foreach my $oslvm ( @{$oslvms} )

	return \%trees;
} ## end sub collect_oslvms

=head2 identity

Returns a hash ref of C<os>, C<os_release>, and C<kernel>, without
collecting anything else. Options are passed on to
L<System::InvAndConf::Host::Inventory::Host/identity>, which takes the
same ones as its C<collect>.

    my $identity = System::InvAndConf->identity;
    # { os => 'freebsd', os_release => 'FreeBSD 14.3-RELEASE-p4', kernel => '14.3-RELEASE-p4' }

=cut

sub identity {
	my ( $class, %opts ) = @_;

	require System::InvAndConf::Host::Inventory::Host;

	return System::InvAndConf::Host::Inventory::Host->identity(%opts);
}

=head2 register_area

Adds an area from another distro, by the module of its entry point,
loading it and placing it and its config units by its C<%AREA>, see
L</Extending>. Registering the same module again does nothing.

Dies, changing nothing, if...

- The module does not load.

- Its name can not be an area's, or is taken.

- Its C<%AREA> has a C<key> or C<sections>, as areas gave them before,
or is otherwise not as in L</Extending>.

- One of its C<%SECTIONS> is not valid, not named for it, without a
path of it, or already given by another area.

- Its C<%SYSTEM> is not valid, see L</System row>.

- An entry of its C<@PARTS> or C<@LATE_PARTS> is not as
L<System::InvAndConf::Area/part_entry> takes.

- A unit's key is taken.

- Its units can not all be placed among the rest, as some would each
wait on another by their C<after>, C<before>, and C<needs>.

    System::InvAndConf->register_area('System::InvAndConf::Poudriere');

=cut

sub register_area {
	my ( $class, $module ) = @_;

	die("register_area needs a module\n") if !defined($module) || $module !~ /\A\w+(?:::\w+)*\z/;
	my $declared = System::InvAndConf::Area::declaration($module);
	my ( $area, $own_sections ) = @{$declared}{qw(area sections)};
	my $key = System::InvAndConf::Area::area_key($module);
	die( $module . ' has a key in its %AREA, but an area is now named for its module, here ' . $key . "\n" )
		if exists( $area->{key} );
	die( $module . ' has sections in its %AREA, which now go in its %SECTIONS' . "\n" ) if exists( $area->{sections} );
	_check_area( $module, $area );

	foreach my $list (qw(parts late_parts)) {
		foreach my $part ( @{ $declared->{$list} } ) {
			if ( !eval { System::InvAndConf::Area::part_entry($part); 1 } ) {
				( my $error = $EVAL_ERROR ) =~ s/\n+\z//;
				die( $module . ' has a bad entry in its @' . uc($list) . ', ' . $error . "\n" );
			}
		}
	}
	if ( $key !~ /\A[a-z][a-z0-9]*\z/ ) {
		die(      $module
				. ' can not be an area, as '
				. $key
				. ', its name, is not letters and digits, starting with a letter'
				. "\n" );
	}
	die( 'area ' . $key . ' of ' . $module . ' is a key the report has of its own' . "\n" ) if $RESERVED_AREAS{$key};
	my ($taken) = grep { $_->[0] eq $key } @AREAS;
	if ( defined($taken) ) {
		return if $taken->[1] eq $module;
		die( 'area ' . $key . ' is already ' . $taken->[1] . "\n" );
	}

	# Its sections are named for it, so none can be one of another area's,
	# and are each at a path of it.
	my $registered = $class->sections;
	foreach my $name ( sort( keys( %{$own_sections} ) ) ) {
		my $refuse = sub { die( $module . ' has a section ' . $name . ' ' . $_[0] . "\n" ) };
		$refuse->( 'not named ' . $key . '_ and more, of lowercase letters, digits, and _' )
			if $name !~ /\A\Q$key\E_[a-z0-9_]+\z/;
		$refuse->( 'that ' . $registered->{$name}{area} . ' already gives' ) if $registered->{$name};
		_check_section( $refuse, $name, $own_sections->{$name} );
		$refuse->('without a path of the area, so nothing could report it')
			if ( ref( $own_sections->{$name} ) eq 'HASH' ? $own_sections->{$name}{path} // '' : '' )
			!~ /\A\Q$key\E(?:\.[a-z0-9_]+)*\z/;
	} ## end foreach my $name ( sort( keys( %{$own_sections}...)))

	# Placed in a copy, so nothing changes if it can not be.
	my @areas = @AREAS;
	splice( @areas, _position( [ map { $_->[0] } @areas ], $key, $area ), 0, [ $key => $module ] );

	# Its %SYSTEM is checked, with the rest, by sections, and its units
	# placed among the rest by _units, so both are run as if it were
	# registered, nothing changed if either dies.
	{
		local @AREAS = @areas;
		$class->sections;
		_units();
	}

	@AREAS = @areas;
	return;
} ## end sub register_area

=head2 register_installed

Registers every area installed from other distros, found as in
L</Finding areas>, each as by L</register_area>. An area whose C<after>
names another found is registered after it, so the order is met
whatever order they are found in. Units are placed whatever order their
areas are registered in, so need no such care. One that does
not load, has an C<%AREA> not as described in L</Extending>, or can not
be registered is left out, the rest still registered.

Returns a hash ref of C<registered>, an array ref of the modules
registered, in that order, and C<errors>, a hash ref of the modules
left out to why.

    my $found = System::InvAndConf->register_installed;
    # { registered => [ 'System::InvAndConf::Poudriere' ], errors => {} }

=cut

sub register_installed {
	my ($class) = @_;

	my %known = map { $_->[1] => 1 } @AREAS;
	my %errors;
	# the AREA of each found and loaded
	my %area_of;
	foreach my $dir ( grep { !ref($_) } @INC ) {
		opendir( my $dir_handle, $dir . '/System/InvAndConf' ) or next;
		my @files = grep { /\A\w+\.pm\z/ } readdir($dir_handle);
		closedir($dir_handle);
		foreach my $file ( sort(@files) ) {
			( my $module = 'System::InvAndConf::' . $file ) =~ s/\.pm\z//;
			next if $known{$module} || exists( $area_of{$module} ) || exists( $errors{$module} );
			# only an area's entry point is loaded, not every module here
			my $text = read_file( $dir . '/System/InvAndConf/' . $file, err_mode => 'quiet' ) // '';
			# declared with our, alone or among others, indented or not
			next if $text !~ /^[ \t]*our\b[^;=\n]*%AREA\b/m;
			my $declared = eval { System::InvAndConf::Area::declaration($module) };
			if ( !$declared ) {
				( $errors{$module} = $EVAL_ERROR ) =~ s/\n.*//s;
				next;
			}
			$area_of{$module} = $declared->{area};
			# one not as described in Extending is left out here, as the
			# ordering below reads it
			if ( !eval { _check_area( $module, $area_of{$module} ); 1 } ) {
				( $errors{$module} = $EVAL_ERROR ) =~ s/\n+\z//;
				delete( $area_of{$module} );
			}
		} ## end foreach my $file ( sort(@files) )
	} ## end foreach my $dir ( grep { !ref($_) } @INC )

	# Which found module has each area, and so which others each must be
	# registered after, as an area is placed among those registered before
	# it. Units are placed whatever order their areas are registered in.
	my %owner_of;
	foreach my $module ( keys(%area_of) ) {
		$owner_of{ System::InvAndConf::Area::area_key($module) } = $module;
	}
	my %waits_for;
	foreach my $module ( keys(%area_of) ) {
		my @after = @{ $area_of{$module}{after} // [] };
		$waits_for{$module} = { map { $_ => 1 } grep { defined($_) && $_ ne $module } map { $owner_of{$_} } @after };
	}

	my @registered;
	while (%waits_for) {
		my @ready = grep {
			my $module = $_;
			!grep { exists( $waits_for{$_} ) } keys( %{ $waits_for{$module} } )
		} sort( keys(%waits_for) );
		# those waiting on each other go in name order, register_area saying if that can not be met
		@ready = sort( keys(%waits_for) ) if !defined( $ready[0] );
		foreach my $module (@ready) {
			delete( $waits_for{$module} );
			if ( eval { $class->register_area($module); 1 } ) {
				push( @registered, $module );
			} else {
				( $errors{$module} = $EVAL_ERROR ) =~ s/\n+\z//;
			}
		}
	} ## end while (%waits_for)

	return { registered => \@registered, errors => \%errors };
} ## end sub register_installed

=head2 areas

Returns the areas, in the order they are collected, as an array ref of
hash refs of C<key>, C<module>, and C<registered>, 1 for an area of
another distro, registered via L</register_area>, else 0. Their
sections are listed by L</sections>.

    my $areas = System::InvAndConf->areas;
    # [ { key => 'host', module => 'System::InvAndConf::Host', registered => 0 }, ...,
    #   { key => 'poudriere', module => 'System::InvAndConf::Poudriere', registered => 1 } ]

=cut

sub areas {
	return [
		map {
			{
				key        => $_->[0],
				module     => $_->[1],
				registered => ( $CORE_AREAS{ $_->[0] } // '' ) eq $_->[1] ? 0 : 1,
			}
		} @AREAS
	];
} ## end sub areas

=head2 sections

Returns a hash ref of every inventory section of every area, those
registered from other distros included, by name. Each is a hash ref of
its definition, see L</Sections>, plus...

- area :: The key of its area.

- under_areas :: 1 for a section of an area from another distro, whose
rows an agent reports under C<areas>, so what stores them can keep
those of an area it does not have, else 0.

C<system> has C<from> and the fields the areas add to it, see
L</System row>. Dies if an area's C<%SECTIONS> or C<%SYSTEM> is not
valid, or two areas give the same name or field of C<system>.

What is returned is kept till the areas change, so is not to be
changed, and a C<%SECTIONS> changed after it was first read is not seen.

    my $sections = System::InvAndConf->sections;
    # { cpus => { area => 'cpu', under_areas => 0, fields => { ... }, path => 'cpu.packages', key => ['package_id'] },
    #   poudriere_jails => { area => 'poudriere', under_areas => 1, key => ['name'], ... }, ... }

=cut

sub sections {
	my $areas_now = join( ',', map { $_->[1] } @AREAS );
	return $sections_cache if defined($sections_cache) && $sections_cache_for eq $areas_now;

	my %sections;
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		my $own = System::InvAndConf::Area::declaration($module)->{sections};
		# an area from another distro, whose sections go under areas of a report
		my $under_areas = ( $CORE_AREAS{$area} // '' ) eq $module ? 0 : 1;
		foreach my $name ( sort( keys( %{$own} ) ) ) {
			my $definition = $own->{$name};
			die( $module . ' has a section not named with lowercase letters, digits, and _' . "\n" )
				if $name !~ /\A[a-z][a-z0-9_]*\z/;
			_check_section( sub { die( $module . ' has a section ' . $name . ' ' . $_[0] . "\n" ) },
				$name, $definition );
			my $path = $definition->{path};
			if ( defined($path) && $path !~ /\A\Q$area\E(?:\.[a-z0-9_]+)*\z/ ) {
				die( $module . ' has a section ' . $name . ' whose path ' . $path . ' is not of the area' . "\n" );
			}
			die( 'section ' . $name . ' is given by both ' . $sections{$name}{area} . ' and ' . $area . "\n" )
				if $sections{$name};
			$sections{$name} = { %{$definition}, area => $area, under_areas => $under_areas };
		} ## end foreach my $name ( sort( keys( %{$own} ) ) )
	} ## end foreach my $area_entry (@AREAS)

	# What each area adds to system, see System row.
	my ( %system_fields, @system_from );
	%system_fields = %{ $sections{system}{fields} // {} } if $sections{system};
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		my $adds = System::InvAndConf::Area::declaration($module)->{system};
		foreach my $path ( sort( keys( %{$adds} ) ) ) {
			my $refuse = sub { die( $module . ' adds ' . $path . ' to system ' . $_[0] . "\n" ) };
			$refuse->('but there is no system section')           if !$sections{system};
			$refuse->('which is not a path of the area')          if $path !~ /\A\Q$area\E(?:\.[a-z0-9_]+)+\z/;
			$refuse->('that is not a hash ref of keys to fields') if ref( $adds->{$path} ) ne 'HASH';
			my %field_of;
			foreach my $key ( sort( keys( %{ $adds->{$path} } ) ) ) {
				$refuse->( 'with ' . $key . ' not an array ref of its field and type' )
					if ref( $adds->{$path}{$key} ) ne 'ARRAY';
				my ( $field, $type ) = @{ $adds->{$path}{$key} };
				$refuse->( 'with ' . $key . ' as a field not named with lowercase letters, digits, and _' )
					if !defined($field) || $field !~ /\A[a-z][a-z0-9_]*\z/ || $STANDARD_COLUMNS{$field};
				$refuse->(
					'with field ' . $field . ' of a type not one of ' . join( ', ', sort( keys(%FIELD_TYPES) ) ) )
					if !defined($type) || !$FIELD_TYPES{$type};
				$refuse->( 'with field ' . $field . ', which system already has' ) if exists( $system_fields{$field} );
				$system_fields{$field} = $type;
				$field_of{$key}        = $field;
			} ## end foreach my $key ( sort( keys( %{ $adds->{$path}...})))
			push( @system_from, [ $path, \%field_of ] );
		} ## end foreach my $path ( sort( keys( %{$adds} ) ) )
	} ## end foreach my $area_entry (@AREAS)
	if ( $sections{system} ) {
		$sections{system} = { %{ $sections{system} }, fields => \%system_fields, from => \@system_from };
	}
	( $sections_cache, $sections_cache_for ) = ( \%sections, $areas_now );

	return \%sections;
} ## end sub sections

=head2 section_digest

Returns a digest of what a section's rows are made of, 16 hex
characters: its fields and their types, its C<key>, and whether that is
lower cased. Two that differ do not agree on a row, so what one sends
the other may drop, leave empty, or key another way. See L</versions>.

- definition :: The section's definition, as from L</sections>.

    System::InvAndConf->section_digest( System::InvAndConf->sections->{cpus} );    # '5f0c1d2a9b3e4c77'

=cut

sub section_digest {
	my ( $class, $definition ) = @_;

	my $fields = $definition->{fields} // {};
	my @lines  = map { $_ . '=' . ( ref( $fields->{$_} ) eq 'HASH' ? $fields->{$_}{type} : $fields->{$_} ) }
		sort( keys( %{$fields} ) );
	# the key as its parts, each its alternatives, each the fields together
	foreach my $part ( @{ $definition->{single} ? [] : $definition->{key} // [] } ) {
		my @alternatives = ref($part) eq 'ARRAY' ? @{$part} : ($part);
		push( @lines, 'key ' . join( ' ', map { ref($_) eq 'ARRAY' ? join( '+', @{$_} ) : $_ } @alternatives ) );
	}
	push( @lines, 'key_lc' ) if $definition->{key_lc};

	return substr( sha256_hex( join( "\n", @lines ) ), 0, 16 );
} ## end sub section_digest

=head2 versions

Returns what this is, for a report to say, so what reads it can tell
when it and what made the report differ: a hash ref of C<library>, the
version of this, C<areas>, a hash ref of each area's key to the version
of its entry point, and C<sections>, a hash ref of each section's name
to its L</section_digest>.

    my $versions = System::InvAndConf->versions;
    # { library => '0.0.1', areas => { host => '0.0.1', ..., poudriere => '0.2.0' },
    #   sections => { cpus => '5f0c1d2a9b3e4c77', ... } }

=cut

sub versions {
	my ($class) = @_;

	my $sections = $class->sections;

	return {
		library  => $VERSION,
		areas    => { map { $_->[0] => $_->[1]->VERSION } @AREAS },
		sections => { map { $_      => $class->section_digest( $sections->{$_} ) } keys( %{$sections} ) },
	};
} ## end sub versions

=head2 row_key

Returns the key of a row of a section, by its C<key> and C<key_lc>, see
L</Sections>: the section's name, then for each part of the key, the
value of its field, or of the first of its alternatives the row has
every field of, those of fields used together joined by C<:>, all
joined by C<|>. A value that is undef, a hash, or an array is empty, as
is a part none of whose alternatives the row has. With C<key_lc>, all
after the name is lower cased.

- name :: The section's name, such as C<block_devices>.

- definition :: Its definition, as from L</sections>.

- row :: The row, a hash ref of its fields.

    System::InvAndConf->row_key( 'packages', $sections->{packages}, { name => 'curl', arch => 'amd64' } );
    # 'packages|curl|amd64'
    System::InvAndConf->row_key( 'block_devices', $sections->{block_devices}, { serial => 'S4EWNX0', name => 'nda0' } );
    # 'block_devices|S4EWNX0'
    System::InvAndConf->row_key( 'time', $sections->{time}, { timezone => 'UTC' } );
    # 'time'

=cut

sub row_key {
	my ( $class, $name, $definition, $row ) = @_;

	# what a field of the row is in a key, undef if it has none
	my $value_of = sub {
		my $value = $row->{ $_[0] };
		return defined($value) && ref($value) ne 'HASH' && ref($value) ne 'ARRAY' ? "$value" : undef;
	};
	my @values;
	foreach my $part ( @{ $definition->{key} // [] } ) {
		my @alternatives = map { ref($_) eq 'ARRAY' ? $_ : [$_] } ( ref($part) eq 'ARRAY' ? @{$part} : ($part) );
		my ($used) = grep {
			my $together = $_;
			!grep { !defined( $value_of->($_) ) } @{$together}
		} @alternatives;
		push( @values, join( ':', map { $value_of->($_) } @{ $used // [] } ) );
	}
	my $rest = join( '|', @values );
	$rest = lc($rest) if $definition->{key_lc};

	return join( '|', $name, @values ? $rest : () );
} ## end sub row_key

=head2 key_fields

Returns an array ref of every field the C<key> of a section names, its
alternatives included, each once, in the order they come, see
L</Sections>. Empty for a section of one row. For what stores rows to
know which fields a key is worked out from.

- definition :: The section's definition, as from L</sections>.

    System::InvAndConf->key_fields( { key => [ 'daemon', [qw(mac client_id name)], 'ip' ] } );
    # [qw(daemon mac client_id name ip)]

=cut

sub key_fields {
	my ( $class, $definition ) = @_;

	my $key = ref( $definition->{key} ) eq 'ARRAY' ? $definition->{key} : [];
	my ( @fields, %seen );
	foreach my $part ( @{$key} ) {
		foreach my $alternative ( ref($part) eq 'ARRAY' ? @{$part} : ($part) ) {
			push( @fields, grep { !$seen{$_}++ } ( ref($alternative) eq 'ARRAY' ? @{$alternative} : ($alternative) ) );
		}
	}

	return \@fields;
} ## end sub key_fields

=head2 volatile

Returns a hash ref of the sections, see L</sections>, to array refs of
their fields that change on their own, such as a Wi-Fi client's signal.
A section with none is left out.

    my $volatile = System::InvAndConf->volatile;
    # { wireless_stations => [qw(signal tx_bitrate rx_bitrate connected_time inactive_ms)], ... }

=cut

sub volatile {
	my $sections = System::InvAndConf->sections;

	return {
		map  { $_ => [ @{ $sections->{$_}{volatile} } ] }
		grep { @{ $sections->{$_}{volatile} // [] } } keys( %{$sections} )
	};
}

# _check_area
#
# Checks the shape of an area's %AREA, see Extending, so one not as
# described is refused saying why, not with a Perl error, by
# register_area, and by register_installed before it orders what it
# found by them.
#
# Args...
#   - module :: The area's module, for the error.
#   - area :: Hash ref of its %AREA, whose after and before, if given,
#     must be array refs of names, and configs, if given, an array ref of
#     hash refs of only key, module, after, before, and needs, the last
#     three as the area's after and before.
#
# Returns nothing. Dies on the first problem, saying it.
#
# Example...
#   _check_area( 'System::InvAndConf::Poudriere', { after => ['zfs'] } );    # fine
#   _check_area( 'System::InvAndConf::Poudriere', { after => 'zfs' } );
#   # dies: System::InvAndConf::Poudriere has an %AREA after that is not an array ref of names
sub _check_area {
	my ( $module, $area ) = @_;

	# 1 if given, but not an array ref of names, as after and before must be
	my $not_names = sub {
		my ($list) = @_;
		return 0 if !defined($list);
		return 1 if ref($list) ne 'ARRAY';
		return ( grep { !defined($_) || ref($_) } @{$list} ) ? 1 : 0;
	};

	foreach my $order_key (qw(after before)) {
		die( $module . ' has an %AREA ' . $order_key . ' that is not an array ref of names' . "\n" )
			if $not_names->( $area->{$order_key} );
	}
	return                                                                       if !defined( $area->{configs} );
	die( $module . ' has configs in its %AREA that is not an array ref' . "\n" ) if ref( $area->{configs} ) ne 'ARRAY';
	foreach my $unit_entry ( @{ $area->{configs} } ) {
		die( $module . ' has a config unit in its %AREA that is not a hash ref of its key, module, and placing' . "\n" )
			if ref($unit_entry) ne 'HASH';
		my $unit    = $unit_entry->{key} // '';
		my @unknown = System::InvAndConf::Util::unknown_keys( $unit_entry, undef, qw(key module after before needs) );
		die( $module . ' has config unit ' . $unit . ' with an ' . $unknown[0] . "\n" ) if defined( $unknown[0] );
		foreach my $order_key (qw(after before needs)) {
			die(      $module
					. ' has config unit '
					. $unit
					. ' whose '
					. $order_key
					. ' is not an array ref of names'
					. "\n" )
				if $not_names->( $unit_entry->{$order_key} );
		} ## end foreach my $order_key (qw(after before needs))
	} ## end foreach my $unit_entry ( @{ $area->{configs} } )

	return;
} ## end sub _check_area

# _check_section
#
# Checks a section's definition, see Sections, as register_area does for
# those of an area from another distro and sections for those of the areas
# here.
#
# Args...
#   - refuse :: Code ref dying with the problem given, saying whose section.
#   - name :: The section's name as reported, such as cpus or
#     poudriere_jails, for its length.
#   - opts :: Hash ref of its definition.
#
# Returns nothing. Dies via refuse on the first problem.
#
# Example...
#   _check_section( sub { die( 'cpu has a section cpus ' . $_[0] . "\n" ) }, 'cpus', $SECTIONS{cpus} );
sub _check_section {
	my ( $refuse, $name, $opts ) = @_;

	$refuse->('that is not a hash') if ref($opts) ne 'HASH';
	my @unknown = grep {
		!/\A(?:path|key|key_lc|find|index|volatile|transient|history|fields|unreported|single|max|oslvm|partial)\z/
		}
		sort( keys( %{$opts} ) );
	$refuse->( 'with '
			. join( ', ', @unknown )
			. ', not path, key, key_lc, find, index, volatile, transient, history, fields, unreported, single, max, oslvm, or partial'
	) if @unknown;
	my $unreported = $opts->{unreported} // [];
	if ( ref($unreported) ne 'ARRAY' || grep { !defined($_) || ref($_) || !/\A\w+\z/ } @{$unreported} ) {
		$refuse->('whose unreported is not an array of field names');
	}
	$refuse->( 'named ' . $name . ', longer than ' . $MAX_SECTION_LENGTH . ' characters' )
		if length($name) > $MAX_SECTION_LENGTH;

	# Every field its key names, each part of it a field or its
	# alternatives, each of those a field or several together.
	my $key = $opts->{key};
	my @key_fields;
	$refuse->('that is single, one row a host, but has a key') if $opts->{single} && defined($key);
	if ( !$opts->{single} ) {
		my $why = 'without a key, an array of the fields telling its rows apart, or for one their alternatives';
		$refuse->($why) if ref($key) ne 'ARRAY';
		foreach my $part ( @{$key} ) {
			my @alternatives = ref($part) eq 'ARRAY' ? @{$part} : ($part);
			$refuse->($why) if !@alternatives;
			foreach my $alternative (@alternatives) {
				my @together = ref($alternative) eq 'ARRAY' ? @{$alternative} : ($alternative);
				$refuse->($why) if !@together || grep { !defined($_) || ref($_) || !/\A\w+\z/ } @together;
				push( @key_fields, @together );
			}
		}
	} ## end if ( !$opts->{single} )
	my $find_fields = $opts->{find} // [];
	if (   ref($find_fields) ne 'ARRAY'
		|| @{$find_fields} > 16
		|| grep { !defined($_) || ref($_) || !/\A\w+\z/ } @{$find_fields} )
	{
		$refuse->('whose find is not an array of up to 16 field names');
	}
	my $volatile = $opts->{volatile} // [];
	if ( ref($volatile) ne 'ARRAY' || grep { !defined($_) || ref($_) || !/\A\w+\z/ } @{$volatile} ) {
		$refuse->('whose volatile is not an array of field names');
	}
	$refuse->('whose max is not a whole number, 1 or more')
		if defined( $opts->{max} ) && $opts->{max} !~ /\A[1-9][0-9]{0,6}\z/;
	if ( defined( $opts->{oslvm} ) ) {
		my $oslvm = $opts->{oslvm};
		if (   ref($oslvm) ne 'HASH'
			|| ( $oslvm->{skipped_list} // '' ) !~ /\A[a-z][a-z0-9_]*\z/
			|| ( $oslvm->{max}          // '' ) !~ /\A[1-9][0-9]{0,6}\z/ )
		{
			$refuse->('whose oslvm is not a hash of skipped_list, the report list of OSLVMs not read, and max');
		}
	}
	# Each of index as the fields looked up together.
	my $index = $opts->{index} // [];
	$refuse->('whose index is not an array of field names, or arrays of them') if ref($index) ne 'ARRAY';
	my @index_fields;
	foreach my $together ( @{$index} ) {
		my @fields_together = ref($together) eq 'ARRAY' ? @{$together} : ($together);
		$refuse->('whose index is not an array of field names, or arrays of them')
			if !@fields_together || grep { !defined($_) || ref($_) || !/\A\w+\z/ } @fields_together;
		push( @index_fields, @fields_together );
	}
	# Where its rows are read from, as a field, and the report path of the
	# list of those not read this time.
	my $partial = $opts->{partial};
	if ( defined($partial) ) {
		my $why = 'whose partial is not a hash of by, a field, and path, the report path of the list of those not read';
		$refuse->($why) if ref($partial) ne 'HASH';
		my @partial_unknown = grep { !/\A(?:by|path)\z/ } sort( keys( %{$partial} ) );
		$refuse->($why)
			if @partial_unknown
			|| ( $partial->{by}   // '' ) !~ /\A[a-z][a-z0-9_]*\z/
			|| ( $partial->{path} // '' ) !~ /\A[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+\z/;
	}
	my $history = $opts->{history};
	my $fields  = $opts->{fields};
	$refuse->('with history but no fields, so it can never get a table for its history')    if $history && !$fields;
	$refuse->('with partial but no fields, so it has no field to tell where a row is from') if $partial && !$fields;
	return                                                                                  if !defined($fields);

	$refuse->('whose fields is not a hash of field names to types') if ref($fields) ne 'HASH';
	foreach my $field ( sort( keys( %{$fields} ) ) ) {
		$refuse->( 'with field "' . $field . '", not lowercase letters, digits, and _, starting with a letter' )
			if $field !~ /\A[a-z][a-z0-9_]*\z/;
		$refuse->( 'with field "' . $field . '", the name of a column every inventory table has' )
			if $STANDARD_COLUMNS{$field};
		my $spec = $fields->{$field};
		my $type = ref($spec) eq 'HASH' ? $spec->{type} : $spec;
		$refuse->( 'with field "' . $field . '" of a type not one of ' . join( ', ', sort( keys(%FIELD_TYPES) ) ) )
			if !defined($type) || ref($type) || !$FIELD_TYPES{$type};
		next if ref($spec) ne 'HASH';
		my @spec_unknown = grep { $_ ne 'type' && $_ ne 'was' } sort( keys( %{$spec} ) );
		$refuse->( 'with field "' . $field . '" having ' . join( ', ', @spec_unknown ) . ', not type or was' )
			if @spec_unknown;
		$refuse->( 'with field "' . $field . '" whose was is not a field name' )
			if defined( $spec->{was} ) && ( ref( $spec->{was} ) || $spec->{was} !~ /\A[a-z][a-z0-9_]*\z/ );
	} ## end foreach my $field ( sort( keys( %{$fields} ) ) )

	foreach my $field ( @{$unreported} ) {
		$refuse->( 'whose unreported names "' . $field . '", which is one of its fields' )
			if exists( $fields->{$field} );
	}
	my %named = ( find => $find_fields, volatile => $volatile, index => \@index_fields );
	$named{key}          = \@key_fields;
	$named{'partial by'} = [ $partial->{by} ] if defined($partial);
	if ( defined($history) ) {
		$refuse->('whose history is not a hash') if ref($history) ne 'HASH';
		my @history_unknown = grep { !/\A(?:mode|ignore|track|keep_days)\z/ } sort( keys( %{$history} ) );
		$refuse->( 'whose history has ' . join( ', ', @history_unknown ) . ', not mode, ignore, track, or keep_days' )
			if @history_unknown;
		$refuse->('whose history mode is not full, presence, or none')
			if defined( $history->{mode} )
			&& ( ref( $history->{mode} ) || $history->{mode} !~ /\A(?:full|presence|none)\z/ );
		$refuse->('whose history has both ignore and track') if $history->{ignore} && $history->{track};
		$refuse->('whose history keep_days is not a whole number of days, 1 or more')
			if defined( $history->{keep_days} ) && $history->{keep_days} !~ /\A[1-9][0-9]{0,5}\z/;
		foreach my $list_name (qw(ignore track)) {
			next if !defined( $history->{$list_name} );
			$refuse->( 'whose history ' . $list_name . ' is not an array of field names' )
				if ref( $history->{$list_name} ) ne 'ARRAY';
			$named{ 'history ' . $list_name } = $history->{$list_name};
		}
	} ## end if ( defined($history) )
	foreach my $list_name ( sort( keys(%named) ) ) {
		foreach my $field ( @{ $named{$list_name} } ) {
			$refuse->( 'whose ' . $list_name . ' names "' . $field . '", not one of its fields' )
				if !exists( $fields->{$field} );
		}
	}
	my %is_volatile = map { $_ => 1 } @{$volatile};
	foreach my $field ( @{ $named{'history track'} // [] } ) {
		$refuse->( 'that tracks "' . $field . '" in history but calls it volatile' ) if $is_volatile{$field};
	}

	return;
} ## end sub _check_section

=head2 config_units

Returns the config units, in the order they are planned and applied, as
an array ref of hash refs of...

- key :: The unit's key, such as C<mounts>.

- module :: Its module.

- area :: The key of the area giving it, such as C<storage>.

- after, before, needs :: Array refs of the units it goes after or
before, and needs, see L</Extending>.

- registered :: 1 for a unit of an area from another distro,
registered via L</register_area>, else 0.

Dies if the units can not be worked out, such as for an area's C<%AREA>
not as in L</Extending>, which L</register_area> refuses before it is
registered.

    my $units = System::InvAndConf->config_units;
    # [ { key => 'bmc', module => 'System::InvAndConf::BMC::Config', area => 'bmc', after => [], before => [],
    #     needs => [], registered => 0 }, ... ]

=cut

sub config_units {
	return [
		map {
			{
				key        => $_->{key},
				module     => $_->{module},
				area       => $_->{area},
				after      => [ @{ $_->{after}  // [] } ],
				before     => [ @{ $_->{before} // [] } ],
				needs      => [ @{ $_->{needs}  // [] } ],
				registered => ( $_->{core} ? 0 : 1 ),
			}
		} @{ _units() }
	];
} ## end sub config_units

=head2 plan

Plans the config units given, in the order of L</config_units>, each by
its module's C<plan>. Nothing is changed.

Takes...

- config :: Hash ref of unit keys to their config, such as
C<< time => { timezone => 'UTC', allow_daemon_change => 1 } >>. Flags, such as
C<force> and those starting C<allow_>, go in the config of the unit they
are for. A unit not given, or given as undef, is left alone. Required.

- UNIT :: A hash ref of C<target> and C<protect> for only that unit, as
each unit means its own by them, such as
C<< locale => { target => { jail => 'www', root => '/jails/www' } } >>.

- dry_run :: Given to every unit, only saying what would be done.

- os, family :: Given to every unit.

Anything else is given to every unit. Each is also given C<planned>,
a hash ref of the units planned before it to their plans, so it can
count on what they will do, such as a dataset an earlier unit makes. It
must not be changed.

Returns a hash ref of...

- order :: Array ref of the units planned, in the order they are to be
applied.

- plans :: Hash ref of those units to their plans.

- skipped :: Array ref of the units that could not be planned.

- errors :: Hash ref of those units to why.

Dies, before anything is planned, if C<config> is not a hash ref, names
a unit that does not exist, is given an option that is not taken flat,
such as C<force>, or a unit is given options other than C<target> and
C<protect>.

    my $plan = System::InvAndConf->plan(
        config  => { zfs => { datasets => { 'zroot/srv' => {} } }, mounts => { mounts => { ... } } },
        dry_run => 1,
    );
    # { order => [qw(zfs mounts)], plans => { zfs => { ... }, mounts => { ... } }, skipped => [], errors => {} }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my $config = $opts{config};
	die("config must be a hash ref\n") if ref($config) ne 'HASH';
	my $units    = _units();
	my %entry_of = map { $_->{key} => $_ } @{$units};
	my @unknown  = sort( grep { !$entry_of{$_} } keys( %{$config} ) );
	die( 'no config unit named ' . join( ', ', @unknown ) . "\n" ) if defined( $unknown[0] );
	foreach my $option (@UNIT_OPTIONS) {
		die( $option . ' must go under a unit, such as locale => { ' . $option . " => ... }\n" )
			if exists( $opts{$option} );
	}
	foreach my $flag ( 'force', grep { /\Aallow_/ } keys(%opts) ) {
		die( $flag . " goes in the config of the unit it is for\n" ) if exists( $opts{$flag} );
	}
	foreach my $unit ( sort( grep { ref( $opts{$_} ) eq 'HASH' && $entry_of{$_} } keys(%opts) ) ) {
		my @not_taken
			= System::InvAndConf::Util::unknown_keys( $opts{$unit}, 'the options of ' . $unit, @UNIT_OPTIONS );
		die( join( ', ', @not_taken ) . ", flags go in its config\n" ) if defined( $not_taken[0] );
	}

	my %shared = %opts;
	delete( @shared{qw(config planned)} );
	foreach my $entry ( @{$units} ) {
		delete( $shared{ $entry->{key} } ) if ref( $shared{ $entry->{key} } ) eq 'HASH';
	}

	my %plan = ( order => [], plans => {}, skipped => [], errors => {} );
	foreach my $entry ( @{$units} ) {
		my ( $unit, $module ) = @{$entry}{qw(key module)};
		next if !defined( $config->{$unit} );

		my $unit_opts = ref( $opts{$unit} ) eq 'HASH' ? $opts{$unit} : {};
		my $unit_plan = eval {
			System::InvAndConf::Util::load_module($module);
			$module->plan( %shared, %{$unit_opts}, config => $config->{$unit}, planned => $plan{plans} );
		};
		if ( ref($unit_plan) ne 'HASH' ) {
			my $error = $EVAL_ERROR || "its plan returned no plan\n";
			$error =~ s/\n+\z//;
			push( @{ $plan{skipped} }, $unit );
			$plan{errors}{$unit} = $error;
			next;
		}
		push( @{ $plan{order} }, $unit );
		$plan{plans}{$unit} = $unit_plan;
	} ## end foreach my $entry ( @{$units} )

	return \%plan;
} ## end sub plan

=head2 apply

Applies a plan from L</plan>, each unit in its C<order> by its module's
C<apply>. A unit failing does not stop the rest, but those needing it,
see L</Config units> and L</Extending>, are not applied, nor are those
needing a unit that could not be planned.

Takes the plan, then...

- timeout :: Seconds each unit may take. Default :: the unit's own

- on_output :: Optional code ref called with each chunk of output as it
comes.

- UNIT :: A hash ref of options for only that unit, such as
C<< services => { timeout => 1800 } >>.

Anything else is given to every unit.

Returns a hash ref of...

- ok :: 1 if every unit given in the config was planned and applied,
else 0.

- results :: Hash ref of the units applied to what their C<apply>
returned.

- errors :: Hash ref of the units not applied, or whose C<apply> died,
to why.

    my $result = System::InvAndConf->apply( $plan, timeout => 600 );
    # { ok => 0, results => { zfs => { ok => 0, steps => [ ... ] } },
    #   errors => { mounts => 'not applied, as zfs failed' } }

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	my $units    = _units();
	my %entry_of = map { $_->{key} => $_ } @{$units};

	my %shared = %opts;
	foreach my $entry ( @{$units} ) {
		delete( $shared{ $entry->{key} } ) if ref( $shared{ $entry->{key} } ) eq 'HASH';
	}

	my %result = ( ok => 1, results => {}, errors => {} );
	# a unit that could not be planned counts as failed for those needing it
	my %failed = map { $_ => 1 } keys( %{ $plan->{errors} // {} } );
	$result{ok} = 0 if %failed;
	foreach my $unit ( @{ $plan->{order} // [] } ) {
		my ($failed_need) = grep { $failed{$_} } @{ ( $entry_of{$unit} // {} )->{needs} // [] };
		if ( defined($failed_need) ) {
			$result{errors}{$unit} = 'not applied, as ' . $failed_need . ' failed';
			$failed{$unit}         = 1;
			$result{ok}            = 0;
			next;
		}
		if ( !defined( $entry_of{$unit} ) ) {
			$result{errors}{$unit} = 'no config unit named ' . $unit;
			$failed{$unit}         = 1;
			$result{ok}            = 0;
			next;
		}

		my $module      = $entry_of{$unit}{module};
		my $unit_opts   = ref( $opts{$unit} ) eq 'HASH' ? $opts{$unit} : {};
		my $unit_result = eval {
			System::InvAndConf::Util::load_module($module);
			$module->apply( $plan->{plans}{$unit}, %shared, %{$unit_opts} );
		};
		if ( ref($unit_result) ne 'HASH' ) {
			my $error = $EVAL_ERROR || "its apply returned no result\n";
			$error =~ s/\n+\z//;
			$result{errors}{$unit} = $error;
			$failed{$unit}         = 1;
			$result{ok}            = 0;
			next;
		}
		$result{results}{$unit} = $unit_result;
		if ( !$unit_result->{ok} ) {
			$failed{$unit} = 1;
			$result{ok} = 0;
		}
	} ## end foreach my $unit ( @{ $plan->{order} // [] } )

	return \%result;
} ## end sub apply

# _units
#
# Works out the config units of the areas in @AREAS, from the configs of
# each one's %AREA, in the order they are planned and applied, see
# _order_units. Kept until @AREAS changes, as sections is, so a %AREA
# changed after it was first read is not seen.
#
# Takes no args.
#
# Returns an array ref of hash refs, each a unit's entry as its area's
# %AREA gives it, a copy, with also...
#   - area :: The key of the area giving it, such as storage.
#   - core :: 1 if that area is one here, 0 if it is from another distro.
#
# Dies if an area does not load, its %AREA is not as _check_area wants, a
# unit is not named with lowercase letters, digits, and _, is named an
# option of plan, has no module, or is named as another area's is, or if
# the units can not all be placed.
#
# Example...
#   [ map { $_->{key} } @{ _units() } ]
#   # [qw(bmc kernel network dhcp_server zfs mounts boot locale logging time users services shares)]
#   _units()->[0];
#   # { key => 'bmc', module => 'System::InvAndConf::BMC::Config', area => 'bmc', core => 1 }
sub _units {
	my $areas_now = join( ',', map { $_->[1] } @AREAS );
	return $units_cache if defined($units_cache) && $units_cache_for eq $areas_now;

	my ( @units, %area_of_unit );
	foreach my $area_entry (@AREAS) {
		my ( $area, $module ) = @{$area_entry};
		my $declared = System::InvAndConf::Area::declaration($module)->{area};
		_check_area( $module, $declared );
		foreach my $unit_entry ( @{ $declared->{configs} // [] } ) {
			my $unit = $unit_entry->{key};
			if ( !defined($unit) || $unit !~ /\A[a-z][a-z0-9_]*\z/ || $RESERVED{$unit} ) {
				die(      $module
						. ' has a config unit not named with lowercase letters, digits, and _, or named an option'
						. "\n" );
			}
			die( $module . ' has no module for config unit ' . $unit . "\n" ) if !defined( $unit_entry->{module} );
			if ( exists( $area_of_unit{$unit} ) ) {
				die(      $module
						. ' has config unit '
						. $unit
						. ', which '
						. $area_of_unit{$unit}
						. ' already gives'
						. "\n" );
			}
			$area_of_unit{$unit} = $area;
			my $core = ( $CORE_AREAS{$area} // '' ) eq $module ? 1 : 0;
			push( @units, { %{$unit_entry}, area => $area, core => $core } );
		} ## end foreach my $unit_entry ( @{ $declared->{configs...}})
	} ## end foreach my $area_entry (@AREAS)

	my $ordered = _order_units( \@units );
	( $units_cache, $units_cache_for ) = ( $ordered, $areas_now );
	return $ordered;
} ## end sub _units

# _order_units
#
# Puts config units in the order they are planned and applied. Each goes
# after those it names in after and needs, and before those it names in
# before. Names that are not among them are left out, so a unit can be
# placed by one that may not be installed. Where that leaves a choice,
# the one given first goes first, so units keep the order of their areas
# and of each area's configs.
#
# Args...
#   - units :: Array ref of the unit entries, hash refs with key, and
#     optionally after, before, and needs, array refs of unit keys, in
#     the order of their areas, then as each area lists them.
#
# Returns a new array ref of the same hash refs, in order. Dies naming
# those left if some can not be placed, as each waits on another of them.
#
# Example...
#   _order_units( [ { key => 'boot', after => ['kernel'] }, { key => 'kernel' }, { key => 'time' } ] );
#   # [ { key => 'kernel' }, { key => 'boot', after => ['kernel'] }, { key => 'time' } ]
#   _order_units( [ { key => 'a', after => ['b'] }, { key => 'b', needs => ['a'] } ] );
#   # dies: config units a and b can not be placed, as each waits on another of them
sub _order_units {
	my ($units) = @_;

	my %index_of = map { $units->[$_]{key} => $_ } 0 .. $#{$units};
	# each unit to those of these it must come after
	my %waits_on = map { $_->{key} => {} } @{$units};
	foreach my $unit ( @{$units} ) {
		foreach my $earlier ( @{ $unit->{after} // [] }, @{ $unit->{needs} // [] } ) {
			$waits_on{ $unit->{key} }{$earlier} = 1 if exists( $index_of{$earlier} );
		}
		foreach my $later ( @{ $unit->{before} // [] } ) {
			$waits_on{$later}{ $unit->{key} } = 1 if exists( $index_of{$later} );
		}
	}

	my @ordered;
	while (%waits_on) {
		my ($next) = sort { $index_of{$a} <=> $index_of{$b} } grep { !%{ $waits_on{$_} } } keys(%waits_on);
		if ( !defined($next) ) {
			my @left = sort { $index_of{$a} <=> $index_of{$b} } keys(%waits_on);
			my $names
				= @left < 3 ? join( ' and ', @left ) : join( ', ', @left[ 0 .. $#left - 1 ] ) . ', and ' . $left[-1];
			die( 'config units ' . $names . " can not be placed, as each waits on another of them\n" );
		}
		push( @ordered, $units->[ $index_of{$next} ] );
		delete( $waits_on{$next} );
		delete( $_->{$next} ) foreach values(%waits_on);
	} ## end while (%waits_on)

	return \@ordered;
} ## end sub _order_units

# _position
#
# Works out where a new area goes in @AREAS, by what it must come after
# and before. It goes right before the first of those it must come
# before, else at the end. Names not in the list are left out, so an area
# can be placed by one that may not be installed. Config units are placed
# by _order_units instead.
#
# Args...
#   - keys :: Array ref of the keys of the areas so far, in order.
#   - key :: The new area's key, for the error.
#   - order :: Hash ref of its %AREA, which may have after and before,
#     array refs of area keys.
#
# Returns the index to splice the area in at, 0 to the number of areas.
# Dies if an area it must come after is not before that index.
#
# Example...
#   my @keys = qw(host cpu storage packages);
#   _position( \@keys, 'poudriere', { after => ['storage'], before => ['packages'] } );    # 3
#   _position( \@keys, 'poudriere', { after => ['storage'] } );                             # 4
#   _position( \@keys, 'poudriere', { after => ['packages'], before => ['storage'] } );    # dies
sub _position {
	my ( $keys, $key, $order ) = @_;

	my %index_of;
	@index_of{ @{$keys} } = ( 0 .. $#{$keys} );
	my @before_at = grep { defined($_) } map { $index_of{$_} } @{ $order->{before} // [] };
	my $position  = defined( $before_at[0] ) ? min(@before_at) : scalar( @{$keys} );
	foreach my $name ( @{ $order->{after} // [] } ) {
		next if !defined( $index_of{$name} );
		if ( $index_of{$name} >= $position ) {
			die( $key . ' can not go after ' . $name . ', as that comes after what it must go before' . "\n" );
		}
	}

	return $position;
} ## end sub _position

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests to
L<https://github.com/VVelox/System-InvAndConf/issues>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Lesser General Public License, Version 2.1, February 1999

=cut

1;
