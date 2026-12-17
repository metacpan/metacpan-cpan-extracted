package System::InvAndConf::Network::Ifconfig;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                         qw(-no_match_vars);
use System::InvAndConf::Network::IP qw();

=head1 NAME

System::InvAndConf::Network::Ifconfig - FreeBSD ifconfig parsing

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Interface groups, as on ifconfig's groups: line, to kinds, checked in
# this order. loopback and epair interfaces are left out.
our @GROUP_KINDS = (
	[ lo     => 'loopback' ],
	[ epair  => 'epair' ],
	[ vlan   => 'vlan' ],
	[ bridge => 'bridge' ],
	[ lagg   => 'lagg' ],
	[ wg     => 'wireguard' ],
	[ wlan   => 'wlan' ],
	[ vxlan  => 'vxlan' ],
	[ tun    => 'tun' ],
	[ tap    => 'tap' ],
	[ gif    => 'gif' ],
	[ gre    => 'gre' ],
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Ifconfig;

    my $interfaces = System::InvAndConf::Network::Ifconfig::parse_interfaces($text);
    my $addresses  = System::InvAndConf::Network::Ifconfig::parse_addresses($text);

=head1 DESCRIPTION

Used for the host's interfaces by
L<System::InvAndConf::Network::Inventory::Links::backends::FreeBSD>, and for the addresses
of VNET jails, via C<ifconfig -j>, by
L<System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD>.

=head1 FUNCTIONS

=head2 parse_interfaces

Parses C<ifconfig> output into network interface items, one per
interface, minus loopback and epair ends. See
L<System::InvAndConf::Network::Inventory::Links/interfaces> for the
fields.

- text :: The output.

- device_info :: Optional code ref called with the name of an interface
whose kind its groups do not give. It returns a hash ref with C<driver>
and C<pci_address> for one with a device behind it, which makes it
C<physical>, or undef. Without it, nothing is physical.

The kind comes from the C<groups:> line, as in C<@GROUP_KINDS>, then
from having a device, else it is C<other>. A VLAN's id and parent are
from its C<vlan:> line, a lagg's members from its C<laggport:> lines,
and a bridge's from its C<member:> lines, with C<members_down> the lagg
ports without C<ACTIVE> in their flags. A lagg's C<mode> is its
C<laggproto>, and a bridge's C<stp> is 1 if any member has C<STP> in its
flags. ifconfig does not say what a wlan sits on, see
L<System::InvAndConf::Network::Inventory::Links::backends::FreeBSD/wlan_parent>.

    my $interfaces = parse_interfaces( $text, sub { return { driver => 'em', pci_address => '0000:00:1f.6' } } );

=cut

sub parse_interfaces {
	my ( $text, $device_info ) = @_;

	my @interfaces;
	foreach my $block ( split( /(?=^\S)/m, $text // '' ) ) {
		# The first line looks like "em0: flags=8863<UP,...> metric 0 mtu 1500".
		next if $block !~ /\A(\S+?):\s+flags=[0-9a-fx]*(?:<([^>]*)>)?.*?\bmtu\s+([0-9]+)/i;
		my $name  = $1;
		my $flags = $2 // '';
		my $mtu   = $3;
		next if grep { $_ eq 'LOOPBACK' } split( /,/, $flags );

		my %groups;
		if ( $block =~ /^\s+groups:\s+(.*?)\s*$/m ) {
			foreach my $group ( split( /\s+/, $1 ) ) {
				$groups{$group} = 1;
			}
		}
		my $kind;
		foreach my $group_kind (@GROUP_KINDS) {
			if ( $groups{ $group_kind->[0] } ) {
				$kind = $group_kind->[1];
				last;
			}
		}
		next if defined($kind) && ( $kind eq 'loopback' || $kind eq 'epair' );

		my $info;
		if ( !defined($kind) && defined($device_info) ) {
			$info = $device_info->($name);
			if ( defined($info) ) {
				$kind = 'physical';
			}
		}
		$kind //= 'other';
		$info //= {};

		my $mac;
		if ( $block =~ /^\s+(?:ether|hwaddr)\s+([0-9a-f:]{17})/mi ) {
			$mac = $1;
		}
		my $media;
		if ( $block =~ /^\s+media:\s+(.*)$/m ) {
			$media = $1;
		}
		my $status;
		if ( $block =~ /^\s+status:\s+(.*)$/m ) {
			$status = $1;
		}
		my $description;
		if ( $block =~ /^\s+description:\s+(.*?)\s*$/m ) {
			$description = $1;
		}
		my $arp = ( grep { $_ eq 'NOARP' } split( /,/, $flags ) ) ? 0 : 1;

		my $parent;
		my $vlan_id;
		my $members;
		# Such as "vlan: 100 vlanproto: 802.1q vlanpcp: 0 parent interface: igb0".
		if ( $kind eq 'vlan' && $block =~ /^\s+vlan:\s+([0-9]+)\b.*?\bparent interface:\s+(\S+)/m ) {
			$vlan_id = $1 + 0;
			$parent  = $2;
			if ( $parent eq '<none>' ) {
				$parent = undef;
			}
		}
		my @ports;
		my @down;
		my $mode;
		my $stp;
		if ( $kind eq 'lagg' ) {
			# Such as "laggport: igb1 flags=1c<ACTIVE,COLLECTING,DISTRIBUTING>".
			foreach my $port_line ( $block =~ /^\s+laggport:\s+(\S+.*)$/mg ) {
				my ( $port, $port_flags ) = $port_line =~ /\A(\S+)\s+flags=[0-9a-fx]*<([^>]*)>/i;
				$port //= ( split( /\s+/, $port_line ) )[0];
				push( @ports, $port );
				push( @down,  $port ) if !grep { $_ eq 'ACTIVE' } split( /,/, $port_flags // '' );
			}
			if ( $block =~ /^\s+laggproto\s+(\S+)/m ) {
				$mode = $1;
			}
		} elsif ( $kind eq 'bridge' ) {
			$stp = 0;
			foreach my $member_line ( $block =~ /^\s+member:\s+(\S+.*)$/mg ) {
				my ( $port, $port_flags ) = $member_line =~ /\A(\S+)\s+flags=[0-9a-fx]*<([^>]*)>/i;
				$port //= ( split( /\s+/, $member_line ) )[0];
				push( @ports, $port );
				$stp = 1 if grep { $_ eq 'STP' } split( /,/, $port_flags // '' );
			}
		}
		if (@ports) {
			$members = join( ',', sort(@ports) );
		}
		my $members_down;
		if (@down) {
			$members_down = join( ',', sort(@down) );
		}

		push(
			@interfaces,
			{
				name         => $name,
				mac          => $mac,
				driver       => $info->{driver},
				pci_address  => $info->{pci_address},
				speed        => media_speed($media),
				mtu          => $mtu,
				kind         => $kind,
				parent       => $parent,
				members      => $members,
				members_down => $members_down,
				mode         => $mode,
				stp          => $stp,
				vlan_id      => $vlan_id,
				description  => $description,
				arp          => $arp,
				raw          => {
					media  => $media,
					status => $status,
				},
			}
		);
	} ## end foreach my $block ( split( /(?=^\S)/m, $text //...))

	return \@interfaces;
} ## end sub parse_interfaces

=head2 parse_addresses

Parses C<ifconfig> output into IP address items for every interface,
sorted by interface and address. Netmasks are turned into prefix
lengths, and addresses in CIDR form are handled too. Temporary IPv6
privacy addresses are left out, as are those
L<System::InvAndConf::Network::IP/address_item> leaves out. A CARP address has
C<vhid> from its line and C<carp_state>, C<MASTER>, C<BACKUP>, or
C<INIT>, from the interface's C<carp:> line for that vhid.

Each has C<origin>, C<slaac> for an IPv6 C<autoconf> address, C<dhcpv6>
for one with a valid lifetime, as C<ifconfig -L> shows, else C<static>,
and C<dhcp_server> undef, as DHCP for IPv4 is found by the backend from
the lease files.

    my $addresses = parse_addresses($text);
    # [ { interface => 'em0', address => '192.0.2.10', prefix_length => 24, family => 'inet',
    #     origin => 'static', dhcp_server => undef } ]

=cut

sub parse_addresses {
	my ($text) = @_;

	my @addresses;
	foreach my $block ( split( /(?=^\S)/m, $text // '' ) ) {
		next if $block !~ /\A(\S+?):\s+flags=/;
		my $interface = $1;
		# Such as "carp: MASTER vhid 1 advbase 1 advskew 0".
		my %carp_state;
		foreach my $carp_line ( $block =~ /^\s+carp:\s+(\S+\s+vhid\s+[0-9]+)/mg ) {
			if ( $carp_line =~ /\A(\S+)\s+vhid\s+([0-9]+)/ ) {
				$carp_state{$2} = $1;
			}
		}
		foreach my $line ( split( /\n/, $block ) ) {
			my $address;
			my $prefix_length;
			my %extras = ( origin => q{static}, dhcp_server => undef );
			if ( $line =~ /\A\s+inet6?\s.*\bvhid\s+([0-9]+)/ ) {
				$extras{vhid}       = $1 + 0;
				$extras{carp_state} = $carp_state{$1};
			}
			# Such as "inet 192.0.2.10 netmask 0xffffff00 broadcast 192.0.2.255"
			# or "inet 192.0.2.10/24".
			if ( $line
				=~ /\A\s+inet\s+(?<address>[0-9.]+)(?:\/(?<prefix>[0-9]+))?(?:.*?\bnetmask\s+(?<netmask>0x[0-9a-f]+))?/i
				)
			{
				$address       = $LAST_PAREN_MATCH{address};
				$prefix_length = $LAST_PAREN_MATCH{prefix};
				my $netmask = $LAST_PAREN_MATCH{netmask};
				if ( !defined($prefix_length) && defined($netmask) ) {
					$prefix_length = _netmask_to_prefix_length($netmask);
				}
			} elsif (
				$line =~ /\A\s+inet6\s+(?<address>[0-9a-f:.%\w]+?)(?:\/(?<prefix>[0-9]+))?(?:\s|\z)(?<rest>.*)\z/i )
			{
				# Such as "inet6 fe80::1%em0 prefixlen 64 scopeid 0x1".
				$address       = $LAST_PAREN_MATCH{address};
				$prefix_length = $LAST_PAREN_MATCH{prefix};
				my $rest = $LAST_PAREN_MATCH{rest};
				next if $rest =~ /\btemporary\b/;
				if ( !defined($prefix_length) && $rest =~ /\bprefixlen\s+([0-9]+)/ ) {
					$prefix_length = $1;
				}
				# autoconf is SLAAC, else a lifetime, from -L, is DHCPv6.
				if ( $rest =~ /\bautoconf\b/ ) {
					$extras{origin} = q{slaac};
				} elsif ( $rest =~ /\bvltime\s+[0-9]+/ ) {
					$extras{origin} = q{dhcpv6};
				}
			} else {
				next;
			}
			my $item = System::InvAndConf::Network::IP::address_item( $interface, $address, $prefix_length, \%extras );
			push( @addresses, $item ) if defined($item);
		} ## end foreach my $line ( split( /\n/, $block ) )
	} ## end foreach my $block ( split( /(?=^\S)/m, $text //...))

	return System::InvAndConf::Network::IP::sort_items( \@addresses );
} ## end sub parse_addresses

# _netmask_to_prefix_length
#
# Turns a hex netmask, as ifconfig prints it on FreeBSD, into a prefix
# length by counting its set bits.
#
# Args...
#   - hex_mask :: The netmask in hex, such as '0xffffff00'.
#
# Returns the number of set bits, such as 24.
#
# Example...
#   _netmask_to_prefix_length('0xffffff00');    # 24
sub _netmask_to_prefix_length {
	my ($hex_mask) = @_;

	my $mask      = hex($hex_mask);
	my $bit_count = 0;
	foreach my $bit ( 0 .. 31 ) {
		if ( $mask & ( 1 << $bit ) ) {
			$bit_count++;
		}
	}

	return $bit_count;
} ## end sub _netmask_to_prefix_length

=head2 parse_link_settings

Parses C<ifconfig -m> output into link setting items, see
L<System::InvAndConf::Network::Inventory::Links/link_settings>, for the interfaces named, or every
one with a C<capabilities=> line if none are. Each capability, such as
C<RXCSUM> or C<TSO4>, is a C<feature> lower cased, C<on> if it is in
the C<options=> line and C<off> if not. The C<media:> line gives the
C<link> group, C<speed> in Mbps, C<duplex>, and C<autoneg>, C<on> for
C<autoselect>.

    my $settings = parse_link_settings( $text, ['igb0'] );
    # [ { interface => 'igb0', group => 'feature', name => 'rxcsum', value => 'on', fixed => 0 }, ... ]

=cut

sub parse_link_settings {
	my ( $text, $names ) = @_;

	my %wanted = map { $_ => 1 } @{ $names // [] };
	my @items;
	foreach my $block ( split( /(?=^\S)/m, $text // '' ) ) {
		next if $block !~ /\A(\S+?):\s+flags=/;
		my $name = $1;
		next if %wanted && !$wanted{$name};
		next if $block !~ /^\s+capabilities=[0-9a-fx]*<([^>]*)>/m;
		my @capabilities = split( /,/, $1 );
		my %on;
		if ( $block =~ /^\s+options=[0-9a-fx]*<([^>]*)>/m ) {
			%on = map { $_ => 1 } split( /,/, $1 );
		}
		foreach my $capability (@capabilities) {
			push(
				@items,
				{
					interface => $name,
					group     => 'feature',
					name      => lc($capability),
					value     => $on{$capability} ? 'on' : 'off',
					fixed     => 0
				}
			);
		} ## end foreach my $capability (@capabilities)
		if ( $block =~ /^\s+media:\s+(.*)$/m ) {
			my $media = $1;
			my $speed = media_speed($media);
			push( @items, { interface => $name, group => 'link', name => 'speed', value => $speed, fixed => 0 } )
				if defined($speed);
			if ( $media =~ /<(half|full)-duplex>/ ) {
				push( @items, { interface => $name, group => 'link', name => 'duplex', value => $1, fixed => 0 } );
			}
			push(
				@items,
				{
					interface => $name,
					group     => 'link',
					name      => 'autoneg',
					value     => ( $media =~ /\bautoselect\b/ ? 'on' : 'off' ),
					fixed     => 0
				}
			);
		} ## end if ( $block =~ /^\s+media:\s+(.*)$/m )
	} ## end foreach my $block ( split( /(?=^\S)/m, $text //...))

	return \@items;
} ## end sub parse_link_settings

=head2 parse_optics

Parses C<ifconfig -v> output into optic items, see
L<System::InvAndConf::Network::Inventory::Links/optics>, one per interface with a C<plugged:> line.
That line, such as C<SFP/SFP+/SFP28 10G Base-SR (LC)>, gives the form
factor, the first word, the type, the rest, and the connector, in
brackets. The C<vendor:> line, such as
C<vendor: FINISAR CORP. PN: FTLX8571D3BCL SN: ABC1234 DATE: 2014-01-01>,
gives the vendor, part, and serial. FreeBSD shows neither the revision
nor the wavelength, so both are undef.

    my $optics = parse_optics($text);
    # [ { interface => 'ix0', form_factor => 'SFP/SFP+/SFP28', type => '10G Base-SR', connector => 'LC', ... } ]

=cut

sub parse_optics {
	my ($text) = @_;

	my @optics;
	foreach my $block ( split( /(?=^\S)/m, $text // '' ) ) {
		next if $block !~ /\A(\S+?):\s+flags=/;
		my $name = $1;
		next if $block !~ /^\s+plugged:\s*(.*?)\s*$/m;
		my $plugged = $1;
		my %optic   = (
			interface   => $name,
			form_factor => undef,
			connector   => undef,
			type        => undef,
			vendor      => undef,
			part        => undef,
			revision    => undef,
			serial      => undef,
			wavelength  => undef,
		);
		if ( $plugged =~ s/\s*\(([^()]*)\)\s*\z// ) {
			$optic{connector} = $1 if $1 ne '';
		}
		if ( $plugged =~ /\A(\S+)(?:\s+(.*))?\z/ ) {
			$optic{form_factor} = $1;
			$optic{type}        = $2 if defined($2) && $2 ne '';
		}
		if ( $block =~ /^\s+vendor:\s*(.*?)\s+PN:\s*(.*?)\s+SN:\s*(.*?)(?:\s+DATE:.*)?\s*$/m ) {
			$optic{vendor} = $1 if $1 ne '';
			$optic{part}   = $2 if $2 ne '';
			$optic{serial} = $3 if $3 ne '';
		}
		push( @optics, \%optic );
	} ## end foreach my $block ( split( /(?=^\S)/m, $text //...))

	return \@optics;
} ## end sub parse_optics

=head2 media_speed

Gets the link speed in Mbps from an ifconfig media line. Returns undef
if there is no active media.

    media_speed('Ethernet autoselect (1000baseT <full-duplex>)');    # 1000
    media_speed('Ethernet autoselect (10Gbase-T <full-duplex>)');    # 10000
    media_speed('Ethernet autoselect');                              # undef

=cut

sub media_speed {
	my ($media) = @_;

	return undef if !defined($media);
	# The active media is in parens, such as "(1000baseT <full-duplex>)".
	return undef if $media !~ /\(([^)]*)\)/;
	my $active = $1;
	if ( $active =~ /\b([0-9.]+)(G?)[bB]ase/ ) {
		my $speed      = $1;
		my $unit       = $2;
		my $multiplier = 1;
		if ( $unit eq 'G' ) {
			$multiplier = 1000;
		}
		return int( $speed * $multiplier );
	}

	return undef;
} ## end sub media_speed

1;
