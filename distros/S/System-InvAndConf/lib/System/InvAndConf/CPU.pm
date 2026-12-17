package System::InvAndConf::CPU;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::CPU - CPU packages, the CPU vulnerabilities the kernel knows of, power settings, and virtualization support

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	cpus => {
		path   => 'cpu.packages',
		fields => {
			package_id   => 'bigint',
			vendor       => 'str',
			model        => 'str',
			family       => 'str',
			model_number => 'str',
			stepping     => 'str',
			cores        => 'bigint',
			threads      => 'bigint',
			max_mhz      => 'bigint',
			microcode    => 'hex',
			flags        => 'list',
		},
		key => ['package_id'],
	},
	cpu_vulnerabilities => {
		transient => 1,
		path      => 'cpu.vulnerabilities',
		fields    => {
			name   => 'text',
			state  => 'text',
			status => 'text',
		},
		key => ['name'],
	},
	numa_nodes => {
		path   => 'cpu.numa',
		fields => {
			node      => 'bigint',
			cpus      => 'text',
			cpu_count => 'bigint',
			memory    => 'bigint',
		},
		key => ['node'],
		max => 1024,
	},
);

# What this area adds to the system section, see
# System::InvAndConf/System row.
our %SYSTEM = (
	'cpu.totals' => {
		packages => [ cpu_packages => 'bigint' ],
		cores    => [ cpu_cores    => 'bigint' ],
		threads  => [ cpu_threads  => 'bigint' ],
	},
	'cpu.power' => {
		governor     => [ cpu_governor     => 'text' ],
		driver       => [ cpu_freq_driver  => 'text' ],
		epp          => [ cpu_epp          => 'text' ],
		turbo        => [ cpu_turbo        => 'boolean' ],
		idle_driver  => [ cpu_idle_driver  => 'text' ],
		cstate_limit => [ cpu_cstate_limit => 'text' ],
		min_mhz      => [ cpu_min_mhz      => 'bigint' ],
		max_mhz      => [ cpu_max_mhz      => 'bigint' ],
	},
	'cpu.virtualization' => {
		extensions => [ virt_extensions => 'text' ],
		iommu      => [ virt_iommu      => 'boolean' ],
		nested     => [ virt_nested     => 'boolean' ],
		hypervisor => [ virt_hypervisor => 'text' ],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{ key => 'packages',        module => 'System::InvAndConf::CPU::Inventory::CPUs' },
	{ key => 'vulnerabilities', module => 'System::InvAndConf::CPU::Inventory::CPUVulnerabilities' },
	{ key => 'totals',         module => 'System::InvAndConf::CPU::Inventory::CPUs', method => 'collect_totals' },
	{ key => 'numa',           module => 'System::InvAndConf::CPU::Inventory::NUMA' },
	{ key => 'power',          module => 'System::InvAndConf::CPU::Inventory::Power' },
	{ key => 'virtualization', module => 'System::InvAndConf::CPU::Inventory::Virtualization' },
);

=head1 SYNOPSIS

    use System::InvAndConf::CPU;

    my $cpu = System::InvAndConf::CPU->collect;
    # { packages => [ ... ], vulnerabilities => [ ... ], totals => { packages => 1, cores => 6, threads => 12 },
    #   numa => [ ... ], power => { ... }, virtualization => { ... } }

=head1 DESCRIPTION

The entry point of the CPU area, C<cpu> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>
yet.

The parts are...

- packages :: L<System::InvAndConf::CPU::Inventory::CPUs>, CPU packages.

- vulnerabilities ::
L<System::InvAndConf::CPU::Inventory::CPUVulnerabilities>, the CPU
vulnerabilities the kernel knows of and whether each is mitigated.

- totals :: L<System::InvAndConf::CPU::Inventory::CPUs/collect_totals>,
the packages, cores, and threads, summed from C<packages>.

- numa :: L<System::InvAndConf::CPU::Inventory::NUMA>, the NUMA nodes,
with their CPUs and memory.

- power :: L<System::InvAndConf::CPU::Inventory::Power>, the frequency
governor and driver, turbo, and C-state limits.

- virtualization :: L<System::InvAndConf::CPU::Inventory::Virtualization>,
the virtualization extension, the IOMMU, nested virtualization, and the
hypervisor module loaded.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $cpu = System::InvAndConf::CPU->collect( want => ['cpu.packages'] );

=cut

1;
