package System::InvAndConf::Host;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Host - the OS, SMBIOS, virtualization, if a reboot is needed, and the slots on the board

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The fields of the system section, one row per host.
our %SYSTEM_FIELDS;
foreach my $str_field (
	qw(
		os os_release distro distro_version distro_like kernel arch hostname
		system_vendor system_product system_version system_serial system_uuid
		board_vendor board_name board_version board_serial
		chassis_vendor chassis_type chassis_serial chassis_asset_tag
		bios_vendor bios_version bios_date
	)
	)
{
	$SYSTEM_FIELDS{$str_field} = 'str';
} ## end foreach my $str_field ( qw( os os_release distro distro_version distro_like kernel arch hostname...))
$SYSTEM_FIELDS{boot_time}          = 'bigint';
$SYSTEM_FIELDS{reboot_required}    = 'boolean';
$SYSTEM_FIELDS{machine_id}         = 'str';
$SYSTEM_FIELDS{fqdn_reverse_match} = 'boolean';
$SYSTEM_FIELDS{mac_profiles}       = 'bigint';
$SYSTEM_FIELDS{ssh_host_keys}      = 'list_exact';
# none is a real answer here, not a placeholder.
foreach my $text_field (qw(virtualization_type virtualization mac mac_mode fqdn)) {
	$SYSTEM_FIELDS{$text_field} = 'text';
}

# What this area adds to the system section from its other parts, see
# System::InvAndConf/System row.
our %SYSTEM = (
	'host.watchdog' => {
		device   => [ watchdog_device   => 'text' ],
		driver   => [ watchdog_driver   => 'text' ],
		timeout  => [ watchdog_timeout  => 'bigint' ],
		active   => [ watchdog_active   => 'boolean' ],
		nowayout => [ watchdog_nowayout => 'boolean' ],
		fed_by   => [ watchdog_fed_by   => 'text' ],
	},
);

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	# There is only ever the one. The other areas add to it, each by its
	# %SYSTEM.
	system => {
		single => 1,
		path   => 'host.system',
		fields => \%SYSTEM_FIELDS,
		find   => [qw(system_serial system_uuid board_serial chassis_serial chassis_asset_tag machine_id ssh_host_keys)],
	},
	fru => {
		path   => 'host.fru',
		find   => [qw(serial part_number)],
		fields => {
			fru_id       => 'text',
			name         => 'text',
			kind         => 'text',
			manufacturer => 'str',
			product      => 'str',
			part_number  => 'str',
			serial       => 'str',
			version      => 'str',
			wattage      => 'bigint',
			source       => 'text',
		},
		key => [qw(source fru_id)],
		max => 1024,
	},
	system_slots => {
		path   => 'host.slots',
		fields => {
			designation     => 'str',
			type            => 'text',
			width           => 'text',
			in_use          => 'boolean',
			length          => 'text',
			slot_id         => 'str',
			address         => 'str',
			characteristics => 'list',
		},
		key => ['designation'],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{ key => 'system',   module => 'System::InvAndConf::Host::Inventory::Host' },
	{ key => 'fru',      module => 'System::InvAndConf::Host::Inventory::FRU' },
	{ key => 'watchdog', module => 'System::InvAndConf::Host::Inventory::Watchdog' },
	{ key => 'slots',    module => 'System::InvAndConf::Host::Inventory::Slots' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Host;

    my $host = System::InvAndConf::Host->collect;
    # { system => { os => 'linux', ... }, fru => [ ... ], watchdog => { device => 'watchdog0', ... }, slots => [ ... ] }

=head1 DESCRIPTION

The entry point of the host area, C<host> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>.

The parts are...

- system :: L<System::InvAndConf::Host::Inventory::Host>, the OS,
SMBIOS, virtualization, the MAC framework, and if a reboot is needed.

- fru :: L<System::InvAndConf::Host::Inventory::FRU>, the replaceable
parts, such as power supplies, from IPMI or SMBIOS.

- watchdog :: L<System::InvAndConf::Host::Inventory::Watchdog>, the
hardware watchdog, and what feeds it.

- slots :: L<System::InvAndConf::Host::Inventory::Slots>, the slots on
the board, from SMBIOS.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $host = System::InvAndConf::Host->collect( want => ['host.system'] );

=cut

1;
