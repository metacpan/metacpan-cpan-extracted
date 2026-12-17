package System::InvAndConf::Memory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Memory - memory, its modules, arrays, and hugepages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	memory_arrays => {
		path   => 'memory.arrays',
		fields => {
			array_id         => 'bigint',
			location         => 'text',
			use              => 'text',
			error_correction => 'text',
			max_capacity     => 'bigint',
			slots            => 'bigint',
			slots_used       => 'bigint',
		},
		key => ['array_id'],
	},
	memory_modules => {
		path   => 'memory.modules',
		find   => ['serial'],
		fields => {
			locator      => 'str',
			bank_locator => 'str',
			size         => 'bigint',
			type         => 'str',
			speed        => 'bigint',
			manufacturer => 'str',
			part_number  => 'str',
			serial       => 'str',
			form_factor  => 'str',
		},
		key => [qw(bank_locator locator)],
	},
	hugepages => {
		path   => 'memory.hugepages',
		fields => {
			size     => 'bigint',
			total    => 'bigint',
			free     => 'bigint',
			reserved => 'bigint',
			surplus  => 'bigint',
		},
		key => ['size'],
		max => 64,
	},
);

# What this area adds to the system section, see
# System::InvAndConf/System row.
our %SYSTEM = (
	'memory.totals' => {
		memory => [ memory_total => 'bigint' ],
		swap   => [ swap_total   => 'bigint' ],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{ key => 'totals',    module => 'System::InvAndConf::Memory::Inventory::Totals' },
	{ key => 'arrays',    module => 'System::InvAndConf::Memory::Inventory::Arrays' },
	{ key => 'modules',   module => 'System::InvAndConf::Memory::Inventory::Memory' },
	{ key => 'hugepages', module => 'System::InvAndConf::Memory::Inventory::Hugepages' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Memory;

    my $memory = System::InvAndConf::Memory->collect;
    # { totals => { memory => 17179869184, swap => 2147483648 }, arrays => [ ... ], modules => [ ... ], hugepages => [ ... ] }

=head1 DESCRIPTION

The entry point of the memory area, C<memory> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>
yet.

The parts are...

- totals :: L<System::InvAndConf::Memory::Inventory::Totals>, total
memory and swap.

- arrays :: L<System::InvAndConf::Memory::Inventory::Arrays>, the memory
arrays of the board, with their ECC, most memory, and slots, and how many
are used.

- modules :: L<System::InvAndConf::Memory::Inventory::Memory>, memory
modules.

- hugepages :: L<System::InvAndConf::Memory::Inventory::Hugepages>, the
hugepages set aside, per page size.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $memory = System::InvAndConf::Memory->collect( want => ['memory.modules'] );

=cut

1;
