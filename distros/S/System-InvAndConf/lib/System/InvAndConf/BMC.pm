package System::InvAndConf::BMC;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                           qw(-no_match_vars);
use System::InvAndConf::Util          qw();
use System::InvAndConf::BMC::Detect   qw();
use System::InvAndConf::BMC::IPMItool qw();

=head1 NAME

System::InvAndConf::BMC - BMC firmware, network settings, and users, via IPMI, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending.
our %AREA = ( configs => [ { key => 'bmc', module => 'System::InvAndConf::BMC::Config' } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	bmc => {
		index  => ['firmware_revision'],
		path   => 'bmc.controllers',
		fields => {
			device            => 'text',
			interface         => 'text',
			reason            => 'text',
			device_id         => 'bigint',
			device_revision   => 'bigint',
			firmware_revision => 'text',
			aux_firmware      => 'text',
			ipmi_version      => 'text',
			manufacturer_id   => 'bigint',
			manufacturer_name => 'text',
			product_id        => 'bigint',
			product_name      => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	bmc_lan => {
		path   => 'bmc.lan',
		find   => [qw(ip mac)],
		fields => {
			channel   => 'bigint',
			ip_source => 'text',
			ip        => 'inet',
			netmask   => 'inet',
			gateway   => 'inet',
			mac       => 'macaddr',
			vlan_id   => 'bigint',
		},
		key => ['channel'],
		max => 16,
	},
	bmc_users => {
		index  => ['name'],
		path   => 'bmc.users',
		fields => {
			channel        => 'bigint',
			user_id        => 'bigint',
			name           => 'text',
			enabled        => 'boolean',
			privilege      => 'text',
			ipmi_messaging => 'boolean',
			link_auth      => 'boolean',
			callin         => 'boolean',
		},
		key => [qw(channel user_id)],
		max => 1024,
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::BMC;

    my $bmc = System::InvAndConf::BMC->collect;

=head1 DESCRIPTION

Reads the host's BMC in band, via its IPMI device and ipmitool, so no
BMC login is needed, only root. Sensors and the event log are left to
monitoring.

- L<System::InvAndConf::BMC::Detect> :: If there is a BMC and if it can be reached.

- L<System::InvAndConf::BMC::IPMItool> :: Running and parsing ipmitool.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- present :: 1 if there is a BMC, else 0, in which case the rest are
undef or empty.

- device :: The IPMI device, such as C</dev/ipmi0>, or undef if missing.

- interface :: Such as C<KCS> or C<SSIF>, if SMBIOS says.

- reason :: Why a BMC that is there could not be read, such as its
driver not being loaded, or undef.

- device_id, device_revision, firmware_revision, aux_firmware,
ipmi_version, manufacturer_id, manufacturer_name, product_id,
product_name :: From C<ipmitool mc info>, see
L<System::InvAndConf::BMC::IPMItool/parse_mc_info>.

- lan :: Array ref of LAN channels, see
L<System::InvAndConf::BMC::IPMItool/parse_lan>.

- users :: Array ref of users for each LAN channel, see
L<System::InvAndConf::BMC::IPMItool/parse_users>.

Returns undef if there is nothing to go by, see
L<System::InvAndConf::BMC::Detect/detect>. Dies if the device is there but
ipmitool is missing or fails.

Takes...

- channels :: Array ref of channels to look for LAN channels in, as
which are used varies by vendor. Default :: 1 to 11

- timeout :: Seconds each ipmitool call may take, as some BMCs are slow
in band. Default :: 30

- os :: As C<$OSNAME>, see L<System::InvAndConf::BMC::Detect/detect>.

    my $bmc = System::InvAndConf::BMC->collect( channels => [ 1, 8 ] );
    # { present => 1, firmware_revision => '1.71', lan => [ { channel => 1, ip => '192.0.2.10', ... } ], ... }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $detected = System::InvAndConf::BMC::Detect::detect(%opts);
	return undef if !defined($detected);

	my %bmc = (
		present   => $detected->{present},
		device    => $detected->{device},
		interface => $detected->{interface},
		reason    => $detected->{reason},
		lan       => [],
		users     => [],
	);
	foreach my $key (
		qw(device_id device_revision firmware_revision aux_firmware ipmi_version manufacturer_id manufacturer_name product_id product_name)
		)
	{
		$bmc{$key} = undef;
	}
	if ( $bmc{present} && defined( $bmc{device} ) ) {
		if ( !defined( System::InvAndConf::Util::find_in_path('ipmitool') ) ) {
			die("ipmitool is not installed, so the BMC can not be read\n");
		}

		local $System::InvAndConf::Util::TIMEOUT = $opts{timeout} // 30;

		my $mc = System::InvAndConf::BMC::IPMItool::mc_info();
		foreach my $key ( keys( %{$mc} ) ) {
			$bmc{$key} = $mc->{$key};
		}

		foreach my $channel ( @{ $opts{channels} // [ 1 .. 11 ] } ) {
			next if !System::InvAndConf::BMC::IPMItool::lan_channel($channel);
			push( @{ $bmc{lan} },   System::InvAndConf::BMC::IPMItool::lan($channel) );
			push( @{ $bmc{users} }, @{ System::InvAndConf::BMC::IPMItool::users($channel) } );
		}
	} ## end if ( $bmc{present} && defined( $bmc{device...}))

	# the BMC as the one row of an inventory, or none without one
	my %controller = map { $_ => $bmc{$_} } grep { !/\A(?:present|lan|users)\z/ } keys(%bmc);
	$bmc{controllers} = $bmc{present} ? [ \%controller ] : [];

	return \%bmc;
} ## end sub collect

1;
