package System::InvAndConf::Network::Inventory::VPN;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Network::Inventory::VPN - configured WireGuard, IPsec, and OpenVPN tunnels

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where each kind's config is looked for, as globs, Linux and FreeBSD.
our @WIREGUARD_GLOBS = ( '/etc/wireguard/*.conf', '/usr/local/etc/wireguard/*.conf' );
our @IPSEC_GLOBS     = (
	'/etc/ipsec.conf',            '/etc/ipsec.d/*.conf',
	'/etc/strongswan/ipsec.conf', '/etc/strongswan/ipsec.d/*.conf',
	'/usr/local/etc/ipsec.conf',  '/usr/local/etc/ipsec.d/*.conf',
);
# The openvpn dirs, configs in each and its client and server subdirs.
our @OPENVPN_DIRS = ( '/etc/openvpn', '/usr/local/etc/openvpn' );

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::VPN;

    my $tunnels = System::InvAndConf::Network::Inventory::VPN->collect;

=head1 DESCRIPTION

Reads the VPN tunnels a host is set up for, from their config, not
their live state, so handshake times, byte counts, and whether a tunnel
is up now, which come and go, are left out.

Keys and secrets are never returned: private keys, preshared keys,
PSKs, and passwords are not kept from what is read, and secrets files,
such as C<ipsec.secrets>, and the files OpenVPN's C<key>, C<tls-auth>,
and the like point to are never read. Inline OpenVPN blocks, such as
C<< <key> >>, are skipped.

- WireGuard :: C</etc/wireguard/*.conf> and
C</usr/local/etc/wireguard/*.conf>, and for interfaces set up another
way, as from rc.conf on FreeBSD, C<wg show all dump>, which needs root.
For those, C<endpoint> is left undef, as the dump gives where a roaming
peer was last seen, not what was set.

- IPsec :: ipsec.conf style config of strongSwan and libreswan,
C</etc/ipsec.conf>, C</etc/ipsec.d/*.conf>, C</etc/strongswan/>, and
the same under C</usr/local/etc>, with C<conn %default> and C<also=>
merged in, a conn named in another's C<also=> being left out as a part
of it. And swanctl connections, from C<swanctl --list-conns>, for
those not already found. swanctl.conf files are not read themselves,
so swanctl connections need it to be running and root.

- OpenVPN :: C<*.conf> and C<*.ovpn> in C</etc/openvpn> and
C</usr/local/etc/openvpn>, and their C<client> and C<server> subdirs.

=head1 METHODS

=head2 collect

Returns an array ref of tunnels, sorted by C<kind>, C<name>, and
C<peer>, empty if there are none...

- kind :: C<wireguard>, C<ipsec>, or C<openvpn>.

- name :: The WireGuard interface, such as C<wg0>, the IPsec
connection, or the OpenVPN config, its path under the openvpn dir
without the extension, such as C<office> or C<client/office>.

- role :: C<peer> for WireGuard, C<client> or C<server> for OpenVPN,
and for IPsec, how it is started, C<start>, C<route>, C<add>,
C<ignore>, or C<trap>, from C<auto>, undef if not set or not known.

- peer :: The WireGuard peer's public key, or the IPsec remote's ID,
C<rightid>, else C<right>. Undef for OpenVPN.

- endpoint :: Where it connects to, the WireGuard peer's C<Endpoint>,
the IPsec remote address, or OpenVPN's first C<remote> as C<host:port>.
Undef if none, as for a WireGuard peer that connects in, or C<%any>.

- listen :: The port it listens on, WireGuard's C<ListenPort> or an
OpenVPN server's C<port>, else undef.

- networks :: What is reached through it, WireGuard's C<AllowedIPs>,
IPsec's C<rightsubnet> or remote traffic selectors, or OpenVPN's
C<server> and C<route> networks as CIDR, sorted and comma separated,
undef if none.

- local_networks :: IPsec's C<leftsubnet> or local traffic selectors,
sorted and comma separated. Undef otherwise.

- source :: The file it is from, or C<wg show all dump> or
C<swanctl --list-conns>.

WireGuard has a row per peer, with the interface's C<listen> on each.
An interface with no peers has a row of its own, C<peer> undef, so it is
still seen.

The commands are not run when C<$System::InvAndConf::Util::ROOT> is
set. For tests, takes C<wg_dump_text> and C<swanctl_text>, their
output.

    my $tunnels = System::InvAndConf::Network::Inventory::VPN->collect;
    # [ { kind => 'wireguard', name => 'wg0', role => 'peer', peer => 'xTIB...=',
    #     endpoint => 'vpn.example.com:51820', listen => undef, networks => '10.0.0.0/24',
    #     local_networks => undef, source => '/etc/wireguard/wg0.conf' } ]

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $commands_ok = $System::InvAndConf::Util::ROOT eq '';
	my @tunnels;

	# WireGuard, the files, then interfaces only the dump knows
	my %wireguard_seen;
	foreach my $file ( _files(@WIREGUARD_GLOBS) ) {
		my $text = System::InvAndConf::Util::read_root($file);
		next if !defined($text);
		( my $interface = basename($file) ) =~ s/\.conf\z//;
		$wireguard_seen{$interface} = 1;
		push( @tunnels, @{ parse_wireguard( $interface, $text, $file ) } );
	}
	my $dump = $opts{wg_dump_text};
	if ( !defined($dump) && $commands_ok && defined( System::InvAndConf::Util::find_in_path('wg') ) ) {
		$dump = System::InvAndConf::Util::run_command( 'wg', 'show', 'all', 'dump' );
	}
	push( @tunnels, grep { !$wireguard_seen{ $_->{name} } } @{ parse_wg_dump($dump) } );

	# IPsec, ipsec.conf style, then swanctl's connections not in those
	my $ipsec_text = '';
	my %ipsec_file_of;
	foreach my $file ( _files(@IPSEC_GLOBS) ) {
		my $text = System::InvAndConf::Util::read_root($file);
		next if !defined($text);
		foreach my $tunnel ( @{ parse_ipsec_conf($text) } ) {
			$tunnel->{source} = $file;
			$ipsec_file_of{ $tunnel->{name} } = $tunnel;
		}
		# %default and also= may be in another file, so parse them together too
		$ipsec_text .= $text . "\n";
	} ## end foreach my $file ( _files(@IPSEC_GLOBS) )
	# Merged parse wins for settings, the per file one for where it is from.
	foreach my $tunnel ( @{ parse_ipsec_conf($ipsec_text) } ) {
		$tunnel->{source} = $ipsec_file_of{ $tunnel->{name} }{source};
		push( @tunnels, $tunnel );
	}
	my $swanctl = $opts{swanctl_text};
	if ( !defined($swanctl) && $commands_ok && defined( System::InvAndConf::Util::find_in_path('swanctl') ) ) {
		$swanctl = System::InvAndConf::Util::run_command( 'swanctl', '--list-conns' );
	}
	push( @tunnels, grep { !$ipsec_file_of{ $_->{name} } } @{ parse_swanctl_conns($swanctl) } );

	# OpenVPN
	foreach my $dir (@OPENVPN_DIRS) {
		foreach my $file (
			_files(
				map { $dir . $_ } qw(/*.conf /*.ovpn /client/*.conf /client/*.ovpn /server/*.conf /server/*.ovpn)
			)
			)
		{
			my $text = System::InvAndConf::Util::read_root($file);
			next if !defined($text);
			( my $name = substr( $file, length($dir) + 1 ) ) =~ s/\.(?:conf|ovpn)\z//;
			push( @tunnels, parse_openvpn( $name, $text, $file ) );
		} ## end foreach my $file ( _files( map { $dir . $_ } ...))
	} ## end foreach my $dir (@OPENVPN_DIRS)

	my @sorted = sort {
			   $a->{kind} cmp $b->{kind}
			|| $a->{name} cmp $b->{name}
			|| ( $a->{peer} // '' ) cmp( $b->{peer} // '' )
	} @tunnels;

	return \@sorted;
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_wireguard

Parses a WireGuard config, as wg-quick reads it, into tunnel rows, one
per C<[Peer]>, or one with C<peer> undef if it has none. C<PrivateKey>
and C<PresharedKey> are not kept.

- interface :: The interface, such as C<wg0>.

- text :: The config.

- source :: The file, for C<source>.

    parse_wireguard( 'wg0', "[Interface]\nListenPort = 51820\n[Peer]\nPublicKey = xTIB...=\nAllowedIPs = 10.0.0.2/32\n", '/etc/wireguard/wg0.conf' );
    # [ { kind => 'wireguard', name => 'wg0', role => 'peer', peer => 'xTIB...=', endpoint => undef,
    #     listen => 51820, networks => '10.0.0.2/32', local_networks => undef, source => '/etc/wireguard/wg0.conf' } ]

=cut

sub parse_wireguard {
	my ( $interface, $text, $source ) = @_;

	my $listen;
	my @peers;
	my $section = '';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/#.*//;
		if ( $line =~ /\A\s*\[\s*(\w+)\s*\]/ ) {
			$section = lc($1);
			push( @peers, {} ) if $section eq 'peer';
			next;
		}
		next if $line !~ /\A\s*(\w+)\s*=\s*(.*?)\s*\z/;
		my ( $key, $value ) = ( lc($1), $2 );
		if ( $section eq 'interface' && $key eq 'listenport' ) {
			$listen = $value;
		} elsif ( $section eq 'peer' && $key =~ /\A(?:publickey|endpoint|allowedips)\z/ ) {
			# AllowedIPs may be given on more than one line
			$peers[-1]{$key} = defined( $peers[-1]{$key} ) ? $peers[-1]{$key} . ',' . $value : $value;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	push( @peers, {} ) if !@peers;
	return [
		map {
			{
				kind           => 'wireguard',
				name           => $interface,
				role           => 'peer',
				peer           => $_->{publickey},
				endpoint       => $_->{endpoint},
				listen         => $listen,
				networks       => _list( $_->{allowedips} ),
				local_networks => undef,
				source         => $source,
			}
		} @peers
	];
} ## end sub parse_wireguard

=head2 parse_wg_dump

Parses C<wg show all dump> into tunnel rows, as L</parse_wireguard>,
with C<endpoint> undef, see L</DESCRIPTION>. Its private and preshared
key columns are not kept.

    parse_wg_dump("wg0\t(priv)\t(pub)\t51820\toff\nwg0\txTIB...=\t(none)\t192.0.2.7:51820\t10.0.0.2/32\t0\t0\t0\toff\n");
    # [ { kind => 'wireguard', name => 'wg0', peer => 'xTIB...=', listen => 51820, networks => '10.0.0.2/32', ... } ]

=cut

sub parse_wg_dump {
	my ($text) = @_;

	# interface to its listen port and peers, in the order seen
	my %interfaces;
	my @order;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields = split( /\t/, $line );
		if ( @fields == 5 ) {
			# interface, private key, public key, listen port, fwmark
			push( @order, $fields[0] ) if !$interfaces{ $fields[0] };
			$interfaces{ $fields[0] }{listen} = $fields[3] eq '0' ? undef : $fields[3];
			$interfaces{ $fields[0] }{peers} //= [];
		} elsif ( @fields >= 9 ) {
			# interface, public key, preshared key, endpoint, allowed ips, ...
			push( @order,                                $fields[0] ) if !$interfaces{ $fields[0] };
			push( @{ $interfaces{ $fields[0] }{peers} }, { peer => $fields[1], networks => $fields[4] } );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	my @tunnels;
	foreach my $interface (@order) {
		my @peers = @{ $interfaces{$interface}{peers} // [] };
		push( @peers, { peer => undef, networks => undef } ) if !@peers;
		foreach my $peer (@peers) {
			my $networks = $peer->{networks};
			$networks = undef if defined($networks) && $networks eq '(none)';
			push(
				@tunnels,
				{
					kind           => 'wireguard',
					name           => $interface,
					role           => 'peer',
					peer           => $peer->{peer},
					endpoint       => undef,
					listen         => $interfaces{$interface}{listen},
					networks       => _list($networks),
					local_networks => undef,
					source         => 'wg show all dump',
				}
			);
		} ## end foreach my $peer (@peers)
	} ## end foreach my $interface (@order)

	return \@tunnels;
} ## end sub parse_wg_dump

=head2 parse_ipsec_conf

Parses ipsec.conf text into tunnel rows, one per C<conn> other than
C<%default> and those only there to be named in another's
C<also=>, with C<%default>'s settings under each and C<also=>
followed, C<source> left undef. Only the settings reported are kept.

    parse_ipsec_conf("conn office\n\tright=198.51.100.1\n\trightsubnet=10.2.0.0/16\n\tauto=start\n");
    # [ { kind => 'ipsec', name => 'office', role => 'start', peer => '198.51.100.1',
    #     endpoint => '198.51.100.1', networks => '10.2.0.0/16', ... } ]

=cut

sub parse_ipsec_conf {
	my ($text) = @_;

	my %wanted = map { $_ => 1 } qw(right rightid rightsubnet leftsubnet auto also);
	my %conns;
	my @order;
	my $conn;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/#.*//;
		if ( $line =~ /\Aconn\s+(\S+)/ ) {
			$conn = $1;
			push( @order, $conn ) if !$conns{$conn};
			$conns{$conn} //= {};
			next;
		}
		# config setup, ca, include, and the like end a conn
		if ( $line =~ /\A\S/ ) {
			$conn = undef;
			next;
		}
		next                   if !defined($conn);
		next                   if $line !~ /\A\s+(\w+)\s*=\s*"?(.*?)"?\s*\z/;
		$conns{$conn}{$1} = $2 if $wanted{$1};
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	# A conn's settings, those it has over those of also= over %default.
	my $settings_of;
	$settings_of = sub {
		my ( $name, $seen ) = @_;
		return {} if $seen->{$name}++ || !$conns{$name};
		my %settings;
		foreach my $also ( split( ' ', $conns{$name}{also} // '' ) ) {
			%settings = ( %settings, %{ $settings_of->( $also, $seen ) } );
		}
		return { %settings, %{ $conns{$name} } };
	};

	# conns named in another's also= are parts of it, not tunnels
	my %included = map { $_ => 1 } map { split( ' ', $_->{also} // '' ) } values(%conns);

	my @tunnels;
	foreach my $name ( grep { $_ ne '%default' && !$included{$_} } @order ) {
		my %settings = ( %{ $conns{'%default'} // {} }, %{ $settings_of->( $name, {} ) } );
		my $remote   = _address( $settings{right} );
		push(
			@tunnels,
			{
				kind           => 'ipsec',
				name           => $name,
				role           => $settings{auto},
				peer           => $settings{rightid} // $remote,
				endpoint       => $remote,
				listen         => undef,
				networks       => _list( $settings{rightsubnet} ),
				local_networks => _list( $settings{leftsubnet} ),
				source         => undef,
			}
		);
	} ## end foreach my $name ( grep { $_ ne '%default' && !...})
	undef($settings_of);

	return \@tunnels;
} ## end sub parse_ipsec_conf

=head2 parse_swanctl_conns

Parses C<swanctl --list-conns> into tunnel rows, the remote address as
C<endpoint>, the remote ID as C<peer>, and the traffic selectors of
every child as C<networks> and C<local_networks>. C<role> is undef, as
it does not show the start action.

    parse_swanctl_conns("office: IKEv2\n  local:  192.0.2.1\n  remote: 198.51.100.1\n  office: TUNNEL\n    local:  10.1.0.0/16\n    remote: 10.2.0.0/16\n");
    # [ { kind => 'ipsec', name => 'office', endpoint => '198.51.100.1', networks => '10.2.0.0/16',
    #     local_networks => '10.1.0.0/16', source => 'swanctl --list-conns', ... } ]

=cut

sub parse_swanctl_conns {
	my ($text) = @_;

	my @conns;
	my $in_remote_auth = 0;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A(\S+):\s+IKE/ ) {
			push( @conns, { name => $1, local => [], remote => [] } );
			$in_remote_auth = 0;
			next;
		}
		next if !@conns;
		my $conn = $conns[-1];
		if ( $line =~ /\A  remote:\s+(.*?)\s*\z/ ) {
			$conn->{address} = $1;
		} elsif ( $line =~ /\A  (local|remote)\b.*authentication:/ ) {
			$in_remote_auth = $1 eq 'remote';
		} elsif ( $line =~ /\A    id:\s+(.*?)\s*\z/ && $in_remote_auth ) {
			$conn->{id} = $1;
		} elsif ( $line =~ /\A    (local|remote):\s+(.*?)\s*\z/ ) {
			# a child's traffic selectors
			push( @{ $conn->{$1} }, split( /\s*,\s*|\s+/, $2 ) );
		} elsif ( $line =~ /\A  \S/ ) {
			$in_remote_auth = 0;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return [
		map {
			my $remote = _address( $_->{address} );
			{
				kind           => 'ipsec',
				name           => $_->{name},
				role           => undef,
				peer           => $_->{id} // $remote,
				endpoint       => $remote,
				listen         => undef,
				networks       => _list( join( ',', @{ $_->{remote} } ) ),
				local_networks => _list( join( ',', @{ $_->{local} } ) ),
				source         => 'swanctl --list-conns',
			}
		} @conns
	];
} ## end sub parse_swanctl_conns

=head2 parse_openvpn

Parses an OpenVPN config into a tunnel row. Inline blocks, such as
C<< <key> >>, are skipped, as are the files it points to.

- name :: The name, as in L</collect>.

- text :: The config.

- source :: The file, for C<source>.

    parse_openvpn( 'office', "client\nremote vpn.example.com 1194 udp\n", '/etc/openvpn/client/office.conf' );
    # { kind => 'openvpn', name => 'office', role => 'client', endpoint => 'vpn.example.com:1194', ... }

=cut

sub parse_openvpn {
	my ( $name, $text, $source ) = @_;

	my %tunnel = (
		kind           => 'openvpn',
		name           => $name,
		role           => undef,
		peer           => undef,
		endpoint       => undef,
		listen         => undef,
		networks       => undef,
		local_networks => undef,
		source         => $source,
	);
	my $port = 1194;
	my ( $remote_host, $remote_port );
	my @networks;
	my $inline;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( defined($inline) ) {
			$inline = undef if $line =~ /\A\s*<\/\Q$inline\E>/;
			next;
		}
		if ( $line =~ /\A\s*<([\w-]+)>/ ) {
			$inline = $1;
			next;
		}
		$line =~ s/\A\s+//;
		next if $line eq '' || $line =~ /\A[#;]/;
		my ( $directive, @args ) = split( /\s+/, $line );
		$directive = lc($directive);
		if ( $directive eq 'client' ) {
			$tunnel{role} = 'client';
		} elsif ( ( $directive eq 'mode' && ( $args[0] // '' ) eq 'server' ) || $directive =~ /\Aserver(?:-bridge)?\z/ )
		{
			$tunnel{role} = 'server';
		} elsif ( $directive eq 'port' || $directive eq 'lport' ) {
			$port = $args[0] if defined( $args[0] );
		} elsif ( $directive eq 'remote' && !defined($remote_host) ) {
			( $remote_host, $remote_port ) = @args;
		}
		if ( ( $directive eq 'server' || $directive eq 'route' ) && defined( $args[1] ) ) {
			my $cidr = _cidr( @args[ 0, 1 ] );
			push( @networks, $cidr ) if defined($cidr);
		} elsif ( ( $directive eq 'server-ipv6' || $directive eq 'route-ipv6' ) && defined( $args[0] ) ) {
			push( @networks, $args[0] );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	$tunnel{role} //= 'client' if defined($remote_host);
	if ( defined($remote_host) ) {
		$tunnel{endpoint} = $remote_host . ':' . ( $remote_port // $port );
	}
	$tunnel{listen}   = $port if ( $tunnel{role} // '' ) eq 'server';
	$tunnel{networks} = _list( join( ',', @networks ) );

	return \%tunnel;
} ## end sub parse_openvpn

# _files
#
# Expands globs of paths under $ROOT, for the config files of a kind.
#
# Args...
#   - globs :: Absolute globs, such as '/etc/wireguard/*.conf'.
#
# Returns the files that exist, without $ROOT, sorted and each once.
#
# Example...
#   _files('/etc/wireguard/*.conf');    # ( '/etc/wireguard/wg0.conf' )
sub _files {
	my (@globs) = @_;

	my $root = $System::InvAndConf::Util::ROOT;
	my %files;
	foreach my $glob (@globs) {
		foreach my $path ( glob( System::InvAndConf::Util::root_path($glob) ) ) {
			next if !-f $path;
			$files{ substr( $path, length($root) ) } = 1;
		}
	}

	return sort( keys(%files) );
} ## end sub _files

# _list
#
# Normalizes a list of networks or the like, as networks is given.
#
# Args...
#   - value :: Comma or space separated text, may be undef.
#
# Returns the items sorted and comma separated, each once, or undef if
# there are none.
#
# Example...
#   _list('10.0.0.2/32, 10.0.1.0/24');    # '10.0.0.2/32,10.0.1.0/24'
sub _list {
	my ($value) = @_;

	my %items = map { $_ => 1 } grep { $_ ne '' } split( /[\s,]+/, $value // '' );
	return undef if !%items;

	return join( ',', sort( keys(%items) ) );
}

# _address
#
# Turns an IPsec remote address into an endpoint, as one that takes any
# peer is none.
#
# Args...
#   - address :: Such as '198.51.100.1', '%any', or undef.
#
# Returns the address, or undef for undef and the %any forms.
#
# Example...
#   _address('%any');    # undef
sub _address {
	my ($address) = @_;

	return undef if !defined($address) || $address eq '' || $address =~ /\A%any/;

	return $address;
}

# _cidr
#
# Turns an IPv4 network and netmask, as OpenVPN gives them, into CIDR.
#
# Args...
#   - network :: Such as '10.8.0.0'.
#   - netmask :: Such as '255.255.255.0'.
#
# Returns the CIDR, such as '10.8.0.0/24', or undef if the mask is not
# a dotted quad of leading ones.
#
# Example...
#   _cidr( '10.8.0.0', '255.255.255.0' );    # '10.8.0.0/24'
sub _cidr {
	my ( $network, $netmask ) = @_;

	return undef if $netmask !~ /\A(\d+)\.(\d+)\.(\d+)\.(\d+)\z/;
	my $bits = unpack( 'B32', pack( 'C4', $1, $2, $3, $4 ) );
	return undef if $bits !~ /\A(1*)0*\z/;

	return $network . '/' . length($1);
}

1;
