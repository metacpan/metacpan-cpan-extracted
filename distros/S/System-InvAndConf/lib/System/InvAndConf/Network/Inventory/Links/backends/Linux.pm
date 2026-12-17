package System::InvAndConf::Network::Inventory::Links::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use File::Basename qw(basename);
use JSON;
use System::InvAndConf::Util          qw();
use System::InvAndConf::Network::IP   qw();
use System::InvAndConf::Network::DHCP qw();

=head1 NAME

System::InvAndConf::Network::Inventory::Links::backends::Linux - Linux network interfaces and IP addresses

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where DHCP clients keep their leases, dhclient, NetworkManager, and
# systemd-networkd, for the server that handed out each DHCP address.
our @LEASE_GLOBS = (
	'/var/lib/dhcp/*.lease*',          '/var/lib/dhclient/*.lease*',
	'/var/lib/NetworkManager/*.lease', '/run/systemd/netif/leases/*',
);

# DEVTYPE values from an interface's uevent to kinds, for interfaces
# without a device link.
our %DEVTYPE_KINDS = (
	bond      => 'bond',
	bridge    => 'bridge',
	vlan      => 'vlan',
	wireguard => 'wireguard',
	vxlan     => 'vxlan',
	tun       => 'tun',
	tap       => 'tap',
	gre       => 'gre',
	gretap    => 'gre',
	ip6gre    => 'gre',
	ip6gretap => 'gre',
	erspan    => 'gre',
	ip6erspan => 'gre',
);

# info_kind values from ip -d link to kinds, for what sysfs does not say.
our %IP_KINDS = (
	%DEVTYPE_KINDS,
	veth    => 'veth',
	macvlan => 'macvlan',
	ipvlan  => 'ipvlan',
);

=head1 DESCRIPTION

- interfaces :: C</sys/class/net/*>, minus loopback and veth ends. One
with a C<device> link is C<physical>. Otherwise the kind is the
C<DEVTYPE> in its C<uevent>, as in C<%DEVTYPE_KINDS>, or a C<bonding>
or C<bridge> dir. What sysfs does not say, such as macvlan, ipvlan, and
veth, is asked of C<ip -d -j link>, once, and only on a real system,
C<$System::InvAndConf::Util::ROOT> being empty. What is left is C<other>,
or veth by its name. Bond members are C<bonding/slaves>, bridge members
C<brif/*>, the parent of a vlan, macvlan, ipvlan, or vxlan the
interface its C<iflink> points at, and a VLAN's id, and its parent if
still unknown, C</proc/net/vlan/config>.

- addresses :: C<ip -j addr show>, C<origin> from each address's flags,
see L</parse_ip_json>, and C<dhcp_server> of a DHCP one from the lease
files matching C<@LEASE_GLOBS>, see L<System::InvAndConf::Network::DHCP>.

- description, arp :: C<ifalias> and the C<IFF_NOARP> bit of C<flags> in
sysfs.

- link_settings :: C<ethtool>, C<-k>, C<-g>, C<-l>, C<-c>, C<-a>, and
C<--show-priv-flags> for each physical interface, see L</link_settings>.

- routes :: C<ip -j route show> and C<ip -j -6 route show>, see
L</parse_ip_route_json>.

- optics :: C<ethtool -m> for each physical interface, see
L</parse_ethtool_module>.

A bond's C<mode> is C<bonding/mode>, a bridge's C<stp> C<bridge/stp_state>,
and C<members_down> the ports whose C<operstate> is not C<up>.

=head1 METHODS

=head2 collect

Returns a hash ref with C<interfaces>, C<addresses>, C<routes>,
C<link_settings>, and C<optics>, the addresses and routes undef if
C<ip> can not be run or gives bad JSON, and the last two empty without
ethtool.

=cut

sub collect {
	my ($class) = @_;

	my $ip = System::InvAndConf::Util::run_command( 'ip', '-j', 'addr', 'show' );

	my %network = ( interfaces => $class->interfaces, addresses => undef, routes => undef, link_settings => [] );
	if ( defined($ip) ) {
		$network{addresses} = eval { parse_ip_json($ip) };
		my $dhcp_servers = System::InvAndConf::Network::DHCP::servers(
			grep { -f $_ }
			map  { glob( System::InvAndConf::Util::root_path($_) ) } @LEASE_GLOBS
		);
		foreach my $address ( grep { $_->{origin} eq 'dhcp' } @{ $network{addresses} // [] } ) {
			$address->{dhcp_server} = $dhcp_servers->{ $address->{address} };
		}
	} ## end if ( defined($ip) )
	$network{routes} = $class->routes;
	my @physical = map { $_->{name} } grep { $_->{kind} eq 'physical' } @{ $network{interfaces} };
	$network{link_settings} = link_settings( \@physical );
	$network{optics}        = optics( \@physical );

	return \%network;
} ## end sub collect

=head2 link_settings

Returns an array ref of link setting items for the physical interfaces
given, from ethtool, see L<System::InvAndConf::Network::Inventory::Links/link_settings>, or an empty
one without ethtool. An interface ethtool can not read is left out.

    my $settings = link_settings( [ 'eth0', 'eth1' ] );

=cut

sub link_settings {
	my ($names) = @_;

	return [] if !defined( System::InvAndConf::Util::find_in_path('ethtool') );
	my @settings;
	foreach my $name ( @{ $names // [] } ) {
		my $main = System::InvAndConf::Util::run_command( 'ethtool', $name );
		next if !defined($main);
		push( @settings, @{ parse_ethtool( $main, $name ) } );
		my %parsers = (
			'-k'                => \&parse_ethtool_features,
			'-g'                => \&parse_ethtool_table,
			'-l'                => \&parse_ethtool_table,
			'-c'                => \&parse_ethtool_coalesce,
			'-a'                => \&parse_ethtool_pause,
			'--show-priv-flags' => \&parse_ethtool_priv_flags,
		);
		foreach my $option ( sort( keys(%parsers) ) ) {
			my $output = System::InvAndConf::Util::run_command( 'ethtool', $option, $name );
			next if !defined($output);
			push( @settings, @{ $parsers{$option}->( $output, $name ) } );
		}
	} ## end foreach my $name ( @{ $names // [] } )

	return \@settings;
} ## end sub link_settings

=head2 optics

Returns an array ref of optic items, see L<System::InvAndConf::Network::Inventory::Links/optics>, for
the physical interfaces given, from C<ethtool -m>, or an empty one
without ethtool. An interface with no module, or whose driver can not
read it, is left out.

    my $optics = optics( [ 'eth0', 'eth1' ] );

=cut

sub optics {
	my ($names) = @_;

	return [] if !defined( System::InvAndConf::Util::find_in_path('ethtool') );
	my @optics;
	foreach my $name ( @{ $names // [] } ) {
		my $output = System::InvAndConf::Util::run_command( 'ethtool', '-m', $name );
		next if !defined($output);
		my $optic = parse_ethtool_module( $output, $name );
		push( @optics, $optic ) if defined($optic);
	}

	return \@optics;
} ## end sub optics

=head2 parse_ethtool_module

Parses C<ethtool -m> output, lines of C<Label : value>, into an optic
item. The form factor and connector are the names in brackets on the
C<Identifier> and C<Connector> lines, the type each C<Transceiver type>
less what comes before its last colon, and the wavelength the
C<Laser wavelength> in whole nm, undef if 0. Returns undef if there is
no C<Identifier> line, as when ethtool only gives a hex dump.

    parse_ethtool_module( "\tIdentifier : 0x03 (SFP)\n\tVendor name : FINISAR CORP.\n", 'eth0' );
    # { interface => 'eth0', form_factor => 'SFP', vendor => 'FINISAR CORP.', ... }

=cut

sub parse_ethtool_module {
	my ( $text, $name ) = @_;

	my %value_of;
	my @types;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([^:]+?)\s*:\s*(.*?)\s*\z/;
		my $label = $1;
		my $value = $2;
		if ( $label eq 'Transceiver type' ) {
			$value =~ s/\A.*:\s*//;
			push( @types, $value ) if $value ne '' && !grep { $_ eq $value } @types;
			next;
		}
		$value_of{$label} //= $value;
	} ## end foreach my $line ( split( /\n/, $text // '' ) )
	return undef if !defined( $value_of{Identifier} );

	# Values such as '0x03 (SFP)', the name being in the brackets.
	my $bracketed = sub {
		my ($value) = @_;
		return undef if !defined($value);
		return $1    if $value =~ /\((.+)\)/;
		return undef;
	};
	my $text_of = sub {
		my ($value) = @_;
		return undef if !defined($value) || $value eq '';
		return $value;
	};
	my $wavelength;
	if ( defined( $value_of{'Laser wavelength'} ) && $value_of{'Laser wavelength'} =~ /\A([0-9]+)(?:\.[0-9]+)?\s*nm/ ) {
		$wavelength = $1 + 0;
		$wavelength = undef if $wavelength == 0;
	}

	return {
		interface   => $name,
		form_factor => $bracketed->( $value_of{Identifier} ),
		connector   => $bracketed->( $value_of{Connector} ),
		type        => ( @types ? join( ', ', @types ) : undef ),
		vendor      => $text_of->( $value_of{'Vendor name'} ),
		part        => $text_of->( $value_of{'Vendor PN'} ),
		revision    => $text_of->( $value_of{'Vendor rev'} ),
		serial      => $text_of->( $value_of{'Vendor SN'} ),
		wavelength  => $wavelength,
	};
} ## end sub parse_ethtool_module

=head2 parse_ethtool

Parses plain C<ethtool NAME> output into C<link> group items, C<speed>
in Mbps, C<duplex>, C<half> or C<full>, C<autoneg>, C<on> or C<off>,
and C<wol>, the wake-on letters, such as C<g>, or C<d> for off, those
not there or unknown left out.

    parse_ethtool( "Settings for eth0:\n\tSpeed: 1000Mb/s\n\tDuplex: Full\n\tAuto-negotiation: on\n\tWake-on: g\n", 'eth0' );
    # [ { interface => 'eth0', group => 'link', name => 'speed', value => '1000', fixed => 0 }, ... ]

=cut

sub parse_ethtool {
	my ( $output, $name ) = @_;

	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A\s*Speed:\s*([0-9]+)Mb\/s/ ) {
			push( @items, _link_item( $name, 'link', 'speed', $1 ) );
		} elsif ( $line =~ /\A\s*Duplex:\s*(Half|Full)/i ) {
			push( @items, _link_item( $name, 'link', 'duplex', lc($1) ) );
		} elsif ( $line =~ /\A\s*Auto-negotiation:\s*(on|off)/ ) {
			push( @items, _link_item( $name, 'link', 'autoneg', $1 ) );
		} elsif ( $line =~ /\A\s*Wake-on:\s*([a-z]+)/ ) {
			push( @items, _link_item( $name, 'link', 'wol', $1 ) );
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@items;
} ## end sub parse_ethtool

=head2 parse_ethtool_features

Parses C<ethtool -k> output into C<feature> group items, one per feature,
such as C<rx-checksumming> or C<generic-receive-offload>, the indented
parts of one, such as C<tx-checksum-ipv4>, included, as C<ethtool -K>
sets those too, with C<on> or C<off>, and C<fixed> 1 for those the
driver does not let change.

    parse_ethtool_features( "Features for eth0:\nrx-checksumming: on\n\ttx-checksum-ipv4: off [fixed]\nlarge-receive-offload: off [fixed]\n", 'eth0' );

=cut

sub parse_ethtool_features {
	my ( $output, $name ) = @_;

	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A\s*([a-z0-9][a-z0-9\-]*):\s*(on|off)(\s*\[fixed\])?/;
		my $item = _link_item( $name, 'feature', $1, $2 );
		$item->{fixed} = $3 ? 1 : 0;
		push( @items, $item );
	}

	return \@items;
} ## end sub parse_ethtool_features

=head2 parse_ethtool_table

Parses C<ethtool -g> or C<-l> output, the pre-set maximums then the
current settings, into items of two groups, C<ring> or C<channel> for
the current values and C<ring_max> or C<channel_max> for the maximums,
named as ethtool has them lower cased with spaces as underscores, such
as C<rx>, C<rx_jumbo>, or C<combined>, C<n/a> ones left out.

    parse_ethtool_table( "Ring parameters for eth0:\nPre-set maximums:\nRX:\t4096\nCurrent hardware settings:\nRX:\t256\n", 'eth0' );

=cut

sub parse_ethtool_table {
	my ( $output, $name ) = @_;

	my $group;
	my $section;
	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A(Ring|Channel) parameters for/ ) {
			$group = lc($1);
		} elsif ( $line =~ /\APre-set maximums:/ ) {
			$section = 'max';
		} elsif ( $line =~ /\ACurrent hardware settings:/ ) {
			$section = 'current';
		} elsif ( defined($group) && defined($section) && $line =~ /\A([A-Za-z][A-Za-z ]*?):\s*([0-9]+)\s*\z/ ) {
			# both taken first, as the s/// below would reset them
			my ( $label, $value ) = ( $1, $2 );
			( my $setting = lc($label) ) =~ s/ /_/g;
			push( @items, _link_item( $name, $section eq 'max' ? $group . '_max' : $group, $setting, $value ) );
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@items;
} ## end sub parse_ethtool_table

=head2 parse_ethtool_coalesce

Parses C<ethtool -c> output into C<coalesce> group items, such as
C<rx-usecs> and C<tx-frames>, plus C<adaptive-rx> and C<adaptive-tx>,
C<n/a> ones left out.

    parse_ethtool_coalesce( "Coalesce parameters for eth0:\nAdaptive RX: off  TX: on\nrx-usecs: 3\nrx-frames: n/a\n", 'eth0' );

=cut

sub parse_ethtool_coalesce {
	my ( $output, $name ) = @_;

	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\AAdaptive RX:\s*(on|off)\s+TX:\s*(on|off)/ ) {
			push( @items,
				_link_item( $name, 'coalesce', 'adaptive-rx', $1 ),
				_link_item( $name, 'coalesce', 'adaptive-tx', $2 ) );
		} elsif ( $line =~ /\A([a-z][a-z0-9\-]*):\s*([0-9]+)\s*\z/ ) {
			push( @items, _link_item( $name, 'coalesce', $1, $2 ) );
		}
	}

	return \@items;
} ## end sub parse_ethtool_coalesce

=head2 parse_ethtool_pause

Parses C<ethtool -a> output into C<pause> group items, C<autoneg>,
C<rx>, and C<tx>, each C<on> or C<off>.

    parse_ethtool_pause( "Pause parameters for eth0:\nAutonegotiate:\ton\nRX:\t\ton\nTX:\t\toff\n", 'eth0' );

=cut

sub parse_ethtool_pause {
	my ( $output, $name ) = @_;

	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A(Autonegotiate|RX|TX):\s*(on|off)/ ) {
			my %names = ( Autonegotiate => 'autoneg', RX => 'rx', TX => 'tx' );
			push( @items, _link_item( $name, 'pause', $names{$1}, $2 ) );
		}
	}

	return \@items;
} ## end sub parse_ethtool_pause

=head2 parse_ethtool_priv_flags

Parses C<ethtool --show-priv-flags> output into C<priv_flag> group
items, each C<on> or C<off>, named as the driver has them, case and all,
such as C<disable-fw-lldp>.

    parse_ethtool_priv_flags( "Private flags for eth0:\nMFP            : off\ndisable-fw-lldp: on\n", 'eth0' );

=cut

sub parse_ethtool_priv_flags {
	my ( $output, $name ) = @_;

	my @items;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A\s*(\S+)\s*:\s*(on|off)\s*\z/;
		push( @items, _link_item( $name, 'priv_flag', $1, $2 ) );
	}

	return \@items;
} ## end sub parse_ethtool_priv_flags

# _link_item
#
# Builds a link setting item.
#
# Args...
#   - interface :: The interface.
#   - group :: The group, such as 'feature'.
#   - name :: The setting.
#   - value :: Its value.
#
# Returns the hash ref.
#
# Example...
#   _link_item( 'eth0', 'link', 'speed', '1000' );
sub _link_item {
	my ( $interface, $group, $name, $value ) = @_;

	return { interface => $interface, group => $group, name => $name, value => $value, fixed => 0 };
}

=head2 routes

Returns an array ref of route items from C<ip -j route show> and
C<ip -j -6 route show>, sorted as L<System::InvAndConf::Network::IP/sort_routes>
does, or undef if either can not be run or gives bad JSON.

=cut

sub routes {
	my @routes;
	foreach my $family (qw(inet inet6)) {
		my @args = ( '-j', 'route', 'show' );
		if ( $family eq 'inet6' ) {
			@args = ( '-j', '-6', 'route', 'show' );
		}
		my $json = System::InvAndConf::Util::run_command( 'ip', @args );
		return undef if !defined($json);
		my $parsed = eval { parse_ip_route_json( $json, $family ) };
		return undef if !defined($parsed);
		push( @routes, @{$parsed} );
	} ## end foreach my $family (qw(inet inet6))

	return System::InvAndConf::Network::IP::sort_routes( \@routes );
} ## end sub routes

=head2 parse_ip_route_json

Parses C<ip -j route show> output for one family into route items, see
L<System::InvAndConf::Network::IP/route_item>. The kind is C<default> for a
C<default> destination, C<connected> for the C<kernel> protocol,
C<static> for C<static> and C<boot>, C<dhcp> for C<dhcp>, and C<dynamic>
for the rest, such as C<ra>, C<bird>, or C<zebra>. Blackhole,
unreachable, and prohibit routes are left out. Dies if it is not valid
JSON.

    my $routes = parse_ip_route_json( $json, 'inet' );
    # [ { destination => 'default', gateway => '192.0.2.1', interface => 'eth0', family => 'inet', metric => 100,
    #     kind => 'default', source => 'static' } ]

=cut

sub parse_ip_route_json {
	my ( $json, $family ) = @_;

	my $entries = JSON->new->decode($json);
	die( 'ip -j route show did not return an array' . "\n" ) if ref($entries) ne 'ARRAY';

	my %kind_of = ( kernel => 'connected', static => 'static', boot => 'static', dhcp => 'dhcp' );
	my @routes;
	foreach my $entry ( @{$entries} ) {
		next if ref($entry) ne 'HASH';
		next if defined( $entry->{type} ) && $entry->{type} ne 'unicast';
		my $destination = $entry->{dst};
		next if !defined($destination);
		my $protocol = $entry->{protocol};
		my $kind     = $kind_of{ $protocol // '' } // 'dynamic';
		if ( $destination eq 'default' ) {
			$kind = 'default';
		}
		my $item = System::InvAndConf::Network::IP::route_item(
			destination => $destination,
			gateway     => $entry->{gateway},
			interface   => $entry->{dev},
			family      => $family,
			metric      => $entry->{metric},
			kind        => $kind,
			source      => $protocol,
		);
		push( @routes, $item ) if defined($item);
	} ## end foreach my $entry ( @{$entries} )

	return \@routes;
} ## end sub parse_ip_route_json

=head2 interfaces

Returns an array ref of network interface items.

=cut

sub interfaces {
	my @dirs = sort( glob( System::InvAndConf::Util::root_path('/sys/class/net/*') ) );

	# ifindex to name, for finding a parent by iflink.
	my %name_of_index;
	foreach my $dir (@dirs) {
		my $index = System::InvAndConf::Util::read_text( $dir . '/ifindex' );
		if ( defined($index) ) {
			$name_of_index{$index} = basename($dir);
		}
	}
	my $vlans = parse_vlan_config( System::InvAndConf::Util::read_root('/proc/net/vlan/config') );
	my $ip_link;

	my @interfaces;
	foreach my $dir (@dirs) {
		my $name = basename($dir);
		my $read = sub {
			my ($file) = @_;
			return System::InvAndConf::Util::read_text( $dir . '/' . $file );
		};
		# IFF_LOOPBACK in the flags, or ARPHRD_LOOPBACK as the type.
		my $flags = $read->('flags') // '';
		next if $flags =~ /\A0x[0-9a-f]+\z/i && hex($flags) & 0x8;
		next if ( $read->('type') // '' ) eq '772';

		my $device = readlink( $dir . '/device' );
		my $uevent = parse_uevent( $read->('uevent') );
		my $kind;
		my $parent;
		my $vlan_id;
		my $members;
		if ( defined($device) ) {
			$kind = 'physical';
		} else {
			$kind = $DEVTYPE_KINDS{ lc( $uevent->{DEVTYPE} // '' ) };
			if ( !defined($kind) && -d $dir . '/bonding' ) {
				$kind = 'bond';
			}
			if ( !defined($kind) && -d $dir . '/bridge' ) {
				$kind = 'bridge';
			}
			if ( !defined($kind) ) {
				$ip_link //= ip_link_info();
				my $info = $ip_link->{$name};
				if ( defined($info) ) {
					$kind    = $info->{kind};
					$parent  = $info->{parent};
					$vlan_id = $info->{vlan_id};
				}
			}
			if ( !defined($kind) && $name =~ /\Aveth/ ) {
				$kind = 'veth';
			}
			$kind //= 'other';
		} ## end else [ if ( defined($device) ) ]
		next if $kind eq 'veth';

		if ( $kind =~ /\A(?:vlan|macvlan|ipvlan|vxlan)\z/ ) {
			my $iflink  = $read->('iflink');
			my $ifindex = $read->('ifindex');
			if ( defined($iflink) && defined($ifindex) && $iflink ne $ifindex ) {
				$parent = $name_of_index{$iflink} // $parent;
			}
		}
		if ( $kind eq 'vlan' ) {
			my $vlan = $vlans->{$name};
			if ( defined($vlan) ) {
				$vlan_id = $vlan->{vlan_id};
				$parent //= $vlan->{parent};
			}
			if ( !defined($vlan_id) ) {
				my $vlan_proc = System::InvAndConf::Util::read_root( '/proc/net/vlan/' . $name ) // '';
				if ( $vlan_proc =~ /\bVID:\s*([0-9]+)/ ) {
					$vlan_id = $1 + 0;
				}
			}
		} ## end if ( $kind eq 'vlan' )
		my @ports;
		my $mode;
		my $stp;
		if ( $kind eq 'bond' ) {
			@ports = sort( split( /\s+/, $read->('bonding/slaves') // '' ) );
			# Such as "802.3ad 4", the name then the number.
			my $bond_mode = $read->('bonding/mode');
			if ( defined($bond_mode) && $bond_mode =~ /\A(\S+)/ ) {
				$mode = $1;
			}
		}
		if ( $kind eq 'bridge' ) {
			@ports = sort( map { basename($_) } glob( $dir . '/brif/*' ) );
			my $stp_state = $read->('bridge/stp_state');
			if ( defined($stp_state) && $stp_state =~ /\A[0-9]+\z/ ) {
				$stp = $stp_state ? 1 : 0;
			}
		}
		my $members_down;
		if (@ports) {
			$members = join( ',', @ports );
			my @down = grep {
				( System::InvAndConf::Util::read_root( '/sys/class/net/' . $_ . '/operstate' ) // 'up' ) ne 'up'
			} @ports;
			if (@down) {
				$members_down = join( ',', @down );
			}
		}
		if ( $kind !~ /\A(?:vlan|macvlan|ipvlan|vxlan)\z/ ) {
			$parent = undef;
		}

		my $driver    = readlink( $dir . '/device/driver' );
		my $speed     = $read->('speed');
		my %interface = (
			name         => $name,
			mac          => $read->('address'),
			driver       => undef,
			pci_address  => undef,
			speed        => undef,
			mtu          => $read->('mtu'),
			kind         => $kind,
			parent       => $parent,
			members      => $members,
			members_down => $members_down,
			mode         => $mode,
			stp          => $stp,
			vlan_id      => $vlan_id,
			description  => $read->('ifalias'),
			arp          => ( $flags =~ /\A0x[0-9a-f]+\z/i && hex($flags) & 0x80 ) ? 0 : 1,
			raw          => {
				operstate => $read->('operstate'),
				duplex    => $read->('duplex'),
			},
		);
		if ( defined($driver) ) {
			$interface{driver} = basename($driver);
		}
		if ( defined($device) && basename($device) =~ /\A[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f]\z/ ) {
			$interface{pci_address} = basename($device);
		}
		if ( defined($speed) && $speed =~ /\A[0-9]+\z/ ) {
			$interface{speed} = $speed;
		}
		push( @interfaces, \%interface );
	} ## end foreach my $dir (@dirs)

	return \@interfaces;
} ## end sub interfaces

=head2 parse_uevent

Parses a sysfs C<uevent> file, lines of C<KEY=value>, into a hash ref.
Returns an empty hash ref for undef.

    parse_uevent("DEVTYPE=wireguard\nINTERFACE=wg0\nIFINDEX=5\n");
    # { DEVTYPE => 'wireguard', INTERFACE => 'wg0', IFINDEX => 5 }

=cut

sub parse_uevent {
	my ($text) = @_;

	my %uevent;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A([A-Za-z0-9_]+)=(.*)\z/ ) {
			$uevent{$1} = $2;
		}
	}

	return \%uevent;
} ## end sub parse_uevent

=head2 parse_vlan_config

Parses C</proc/net/vlan/config> into a hash ref of VLAN interface names
to hash refs of C<vlan_id> and C<parent>. Returns an empty hash ref for
undef, as when no VLAN exists.

    parse_vlan_config("VLAN Dev name\t | VLAN ID\nName-Type: VLAN_NAME_TYPE_RAW_PLUS_VID_NO_PAD\neth0.100       | 100  | eth0\n");
    # { 'eth0.100' => { vlan_id => 100, parent => 'eth0' } }

=cut

sub parse_vlan_config {
	my ($text) = @_;

	my %vlans;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A(\S+)\s*\|\s*([0-9]+)\s*\|\s*(\S+)\s*\z/;
		$vlans{$1} = { vlan_id => $2 + 0, parent => $3 };
	}

	return \%vlans;
} ## end sub parse_vlan_config

=head2 ip_link_info

Runs C<ip -d -j link show> and returns what L</parse_ip_link_json>
makes of it. Empty if C<$System::InvAndConf::Util::ROOT> is set, as
the answer would be the real system's, or ip is missing or fails.

    my $info = ip_link_info();

=cut

sub ip_link_info {
	return {} if $System::InvAndConf::Util::ROOT ne '';

	my $json = System::InvAndConf::Util::run_command( 'ip', '-d', '-j', 'link', 'show' );
	return {} if !defined($json);

	return eval { parse_ip_link_json($json) } // {};
}

=head2 parse_ip_link_json

Parses C<ip -d -j link show> output into a hash ref of the names of the
interfaces with link info, which physical ones lack, to hash refs of
C<kind>, as in C<%IP_KINDS> or C<other>, C<parent>, the C<link> it sits
on or undef, and C<vlan_id>, for a VLAN. A tun of type tap is C<tap>.
Dies if it is not valid JSON.

    my $info = parse_ip_link_json($json);
    # { 'macvlan0' => { kind => 'macvlan', parent => 'eth0', vlan_id => undef },
    #   'eth0.100' => { kind => 'vlan', parent => 'eth0', vlan_id => 100 } }

=cut

sub parse_ip_link_json {
	my ($json) = @_;

	my $links = JSON->new->decode($json);
	die( 'ip -d -j link show did not return an array' . "\n" ) if ref($links) ne 'ARRAY';

	my %info;
	foreach my $link ( @{$links} ) {
		next if ref($link) ne 'HASH';
		next if !defined( $link->{ifname} );
		next if ref( $link->{linkinfo} ) ne 'HASH';
		my $info_kind = $link->{linkinfo}{info_kind};
		next if !defined($info_kind);
		my $data = $link->{linkinfo}{info_data};
		if ( ref($data) ne 'HASH' ) {
			$data = {};
		}
		my $kind = $IP_KINDS{$info_kind} // 'other';
		if ( $info_kind eq 'tun' && ( $data->{type} // '' ) eq 'tap' ) {
			$kind = 'tap';
		}
		my %entry = (
			kind    => $kind,
			parent  => $link->{link} // $data->{link},
			vlan_id => undef,
		);
		if ( $kind eq 'vlan' && defined( $data->{id} ) && $data->{id} =~ /\A[0-9]+\z/ ) {
			$entry{vlan_id} = $data->{id} + 0;
		}
		$info{ $link->{ifname} } = \%entry;
	} ## end foreach my $link ( @{$links} )

	return \%info;
} ## end sub parse_ip_link_json

=head2 parse_ip_json

Parses C<ip -j addr show> output into IP address items, sorted by
interface and address. Host and link scoped addresses, and temporary
IPv6 privacy ones, are left out. Dies if it is not valid JSON.

    my $addresses = parse_ip_json($json);
    # [
    #     {
    #         interface     => 'eth0',
    #         address       => '192.0.2.10',
    #         prefix_length => 24,
    #         family        => 'inet',
    #         origin        => 'static',
    #         dhcp_server   => undef,
    #     },
    # ]

=cut

sub parse_ip_json {
	my ($json) = @_;

	my $interfaces = JSON->new->decode($json);
	die( 'ip -j addr show did not return an array' . "\n" ) if ref($interfaces) ne 'ARRAY';

	my @addresses;
	foreach my $interface ( @{$interfaces} ) {
		next if ref($interface) ne 'HASH';
		next if ref( $interface->{addr_info} ) ne 'ARRAY';
		foreach my $info ( @{ $interface->{addr_info} } ) {
			next if ref($info) ne 'HASH';
			next if ( $info->{family} // '' ) !~ /\Ainet6?\z/;
			next if ( $info->{scope}  // '' ) =~ /\A(?:host|link)\z/;
			next if $info->{temporary};
			# An address with a lifetime, dynamic, came from DHCP. For IPv6 it is
			# SLAAC if the kernel says it came from a router advertisement, or it
			# is the base of privacy addresses, else DHCPv6 for a /128.
			my $origin = q{static};
			if ( $info->{family} eq q{inet} ) {
				$origin = q{dhcp} if $info->{dynamic};
			} elsif ( $info->{mngtmpaddr} || ( $info->{protocol} // q{} ) eq q{kernel_ra} ) {
				$origin = q{slaac};
			} elsif ( $info->{dynamic} ) {
				$origin = ( $info->{prefixlen} // 0 ) == 128 ? q{dhcpv6} : q{slaac};
			}
			my $item = System::InvAndConf::Network::IP::address_item( $interface->{ifname}, $info->{local},
				$info->{prefixlen}, { origin => $origin, dhcp_server => undef } );
			push( @addresses, $item ) if defined($item);
		} ## end foreach my $info ( @{ $interface->{addr_info} })
	} ## end foreach my $interface ( @{$interfaces} )

	return System::InvAndConf::Network::IP::sort_items( \@addresses );
} ## end sub parse_ip_json

1;
