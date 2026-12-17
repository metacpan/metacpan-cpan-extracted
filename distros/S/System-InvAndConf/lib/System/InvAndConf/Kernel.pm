package System::InvAndConf::Kernel;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Kernel - sysctls and kernel modules, listed and managed, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending.
our %AREA = ( configs => [ { key => 'kernel', module => 'System::InvAndConf::Kernel::Config' } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	sysctls => {
		index  => ['name'],
		path   => 'kernel.sysctls',
		fields => {
			name      => 'text',
			value     => 'text_empty',
			persisted => 'text_empty',
		},
		key => ['name'],
		max => 50000,
	},
	kernel_modules => {
		index  => ['name'],
		path   => 'kernel.modules',
		fields => {
			name        => 'text',
			loaded      => 'boolean',
			builtin     => 'boolean',
			persisted   => 'boolean',
			blacklisted => 'boolean',
			refs        => 'bigint',
			taint       => 'list',
		},
		key => ['name'],
		max => 50000,
	},
);

# What this area adds to the system section, see
# System::InvAndConf/System row.
our %SYSTEM = (
	'kernel.taint' => {
		number   => [ kernel_taint       => 'bigint' ],
		flags    => [ kernel_taint_flags => 'list' ],
		lockdown => [ kernel_lockdown    => 'text' ],
	},
	'kernel.crash_dumps' => {
		enabled          => [ crash_enabled    => 'boolean' ],
		requested        => [ crash_requested  => 'text' ],
		reserved         => [ crash_reserved   => 'bigint' ],
		device           => [ crash_device     => 'text' ],
		target           => [ crash_target     => 'text' ],
		collector        => [ crash_collector  => 'text' ],
		coredump_storage => [ coredump_storage => 'text' ],
	},
);

# The parts of the area, each a key of its tree, with the module and
# method that collects it, in the order they are collected.
our @PARTS = (
	{ key => 'sysctls',     module => 'System::InvAndConf::Kernel::Inventory::Sysctl',  method => 'inventory' },
	{ key => 'modules',     module => 'System::InvAndConf::Kernel::Inventory::Modules', method => 'inventory' },
	{ key => 'taint',       module => 'System::InvAndConf::Kernel::Inventory::Taint' },
	{ key => 'crash_dumps', module => 'System::InvAndConf::Kernel::Inventory::CrashDumps' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Kernel;

    # on Linux, the sysctls kept for the next boot, the posture ones, and those matching globs, the modules,
    # the taint, and crash dumps
    my $kernel = System::InvAndConf::Kernel->collect( sysctls => { globs => ['net.ipv4.tcp_*'] } );
    # { sysctls => [ ... ], modules => [ ... ], taint => { number => 0, flags => [], lockdown => 'none', modules => {} },
    #   crash_dumps => { enabled => 1, ... } }

    # setting them up as a config says, here for FreeBSD
    use System::InvAndConf::Kernel::Config;
    my $plan = System::InvAndConf::Kernel::Config->plan(
        config => {
            sysctl  => { set => { 'kern.ipc.somaxconn' => 4096 }, absent => ['kern.ipc.maxsockbuf'] },
            modules => { if_wg => 'present', cuse => 'absent' },
            allow_remove => 1,
        },
    );
    my $result = System::InvAndConf::Kernel::Config->apply($plan);

=head1 DESCRIPTION

The entry point of the kernel area, C<kernel> in the report of
L<System::InvAndConf/collect>. Works with the running kernel of the
host, and what it is set to at boot.
L<System::InvAndConf::Kernel::Config> sets sysctls, and loads, unloads,
and blacklists modules, now and for the next boot.

The parts are...

- sysctls :: L<System::InvAndConf::Kernel::Inventory::Sysctl/inventory>,
the sysctls kept for the next boot, the posture ones, and those matching
C<globs>, given as C<< sysctls => { globs => [...] } >>.

- modules :: L<System::InvAndConf::Kernel::Inventory::Modules/inventory>,
which modules are loaded, built in, loaded at boot, and blacklisted.

- taint :: L<System::InvAndConf::Kernel::Inventory::Taint>, the taint
flags, decoded, and the lockdown mode, on Linux, skipped on FreeBSD, as
it gives undef there.

- crash_dumps :: L<System::InvAndConf::Kernel::Inventory::CrashDumps>,
whether a kernel panic would leave a dump, where it goes, and what
systemd-coredump does with program cores.

Sysctl and Modules pick a backend by OS, as
C<System::InvAndConf::Kernel::Inventory::$type::backends::$os_type>, see
L<System::InvAndConf::Type>, as does CrashDumps. Taint has no backends,
as it only reads Linux's C</proc/sys/kernel/tainted> and lockdown file.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>,
C<os>, and C<family>, and options for a part under its key, such as
C<< sysctls => { globs => ['vm.*'] } >>. A part that could not be
collected is left out and its path put in C<skipped> of C<collected>, if
given.

    my $kernel = System::InvAndConf::Kernel->collect( want => ['kernel.sysctls'], sysctls => { globs => ['vm.*'] } );
    # { sysctls => [ { name => 'vm.swappiness', value => '60', persisted => undef }, ... ] }

=cut

1;
