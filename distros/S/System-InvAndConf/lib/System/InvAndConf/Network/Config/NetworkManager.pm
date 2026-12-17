package System::InvAndConf::Network::Config::NetworkManager;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                             qw(-no_match_vars);
use System::InvAndConf::Network::Config qw();
use System::InvAndConf::Network::IP     qw();
use System::InvAndConf::Steps           qw();
use System::InvAndConf::Util            qw();

=head1 NAME

System::InvAndConf::Network::Config::NetworkManager - setting a Linux host's network up through NetworkManager

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where NetworkManager keeps the connections nmcli makes.
our $CONNECTIONS_DIR = '/etc/NetworkManager/system-connections';

# The settings compared and set, by connection kind.
our %SETTINGS = (
	physical => [qw(connection.interface-name 802-3-ethernet.mtu)],
	bond     => [qw(connection.interface-name 802-3-ethernet.mtu bond.options)],
	vlan     => [qw(connection.interface-name 802-3-ethernet.mtu vlan.parent vlan.id)],
	bridge   => [qw(connection.interface-name 802-3-ethernet.mtu bridge.stp)],
);
our @ADDRESS_SETTINGS
	= qw(ipv4.method ipv4.addresses ipv4.gateway ipv4.routes ipv6.method ipv6.addresses ipv6.gateway ipv6.routes);
our @PORT_SETTINGS = qw(connection.master connection.slave-type);

=head1 DESCRIPTION

The NetworkManager backend of L<System::InvAndConf::Network::Config>, through
C<nmcli>. Each interface in the config is a connection named
C<TOOL-NAME>, TOOL being L<System::InvAndConf::Util/tool_name>,
added if missing, or changed where its settings differ, then brought up,
members before what they are in. A member of a bond or bridge is its
own ethernet connection with the bond or bridge as its master, and a
vlan that is a bridge member likewise, so every member needs an entry in
the config. One no longer a member has its master cleared. An absent
interface has its
connection deleted, and its device too for a bond, vlan, or bridge.
Any other profile bound to an interface the config sets up has its
C<connection.autoconnect> turned off, so it can not come up in place of
C<TOOL-NAME> at boot. Only connections starting C<TOOL-> are its own, so
those made under another tool name are treated as any other profile.

Gateways are C<ipv4.gateway> and C<ipv6.gateway>, static routes
C<ipv4.routes> and C<ipv6.routes> on the interface that covers the
gateway, DHCP C<ipv4.method auto>, and addresses C<manual>. Without
either, IPv4 is C<disabled> and IPv6 C<auto>, as NetworkManager has it
by default.

The files to copy for a rollback are the connections' keyfiles under
C</etc/NetworkManager/system-connections>, from C<nmcli> for those that
exist and the default name for new ones, and a rollback reloads them
with C<nmcli connection reload> and brings the restored connections up.

=head1 METHODS

=head2 plan

Adds the steps for the config to the planning state, see
L<System::InvAndConf::Network::Config/plan>.

=cut

sub plan {
	my ( $class, $state ) = @_;

	my $config = $state->{config};
	my $facts  = $state->{facts};
	my $plan   = $state->{plan};
	my %live   = map { $_->{name} => $_ } @{ $facts->{network}{interfaces} // [] };
	# what starts the names of the connections this module owns
	my $connection_prefix = System::InvAndConf::Util::tool_name() . '-';

	my $existing = connections();
	if ( !defined($existing) ) {
		System::InvAndConf::Steps::skip( $plan, 'backend', 'nmcli', 'nmcli connection show failed', 1 );
		return;
	}
	my %routes_of;
	foreach my $route ( @{ $config->{routes} } ) {
		my $interface = System::InvAndConf::Network::Config::route_interface( $config, $route );
		if ( !defined($interface) || ( $config->{interfaces}{$interface}{state} // 'absent' ) ne 'present' ) {
			System::InvAndConf::Steps::skip( $plan, 'route', $route->{destination},
				'no interface in the config covers its gateway', 1 );
			next;
		}
		push( @{ $routes_of{$interface} }, $route );
	}
	my %master_of;
	foreach my $name ( keys( %{ $config->{interfaces} } ) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		foreach my $member ( @{ $entry->{members} } ) {
			$master_of{$member} = [ $entry->{kind}, $name ];
		}
	}

	my @up;
	my @restored;
	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		my $entry      = $config->{interfaces}{$name};
		my $connection = $connection_prefix . $name;
		my $have       = $existing->{$connection};
		my $keyfile    = defined($have)
			&& defined( $have->{file} ) ? $have->{file} : $CONNECTIONS_DIR . '/' . $connection . '.nmconnection';

		if ( $entry->{state} eq 'absent' ) {
			next if !defined($have) && !defined( $live{$name} );
			push( @{ $plan->{rollback_paths} }, $keyfile )    if defined($have);
			push( @restored,                    $connection ) if defined($have);
			_add(
				$state, $name,
				'delete the connection ' . $connection,
				[ 'nmcli', 'connection', 'delete', $connection ]
			) if defined($have);
			if ( defined( $live{$name} ) && $entry->{kind} ne 'physical' ) {
				_add( $state, $name, 'delete ' . $name, [ 'nmcli', 'device', 'delete', $name ] );
			}
			push( @{ $plan->{touches} }, $name );
			next;
		} ## end if ( $entry->{state} eq 'absent' )

		my $wanted = settings( $config, $name, $routes_of{$name} // [], $master_of{$name} );
		my @differ;
		if ( defined($have) ) {
			# One no longer a bond or bridge member has its master cleared, else
			# it stays a port and its addresses never apply.
			my @compared = @{$wanted};
			push( @compared, map { [ $_, '' ] } @PORT_SETTINGS ) if !defined( $master_of{$name} );
			my $current = connection_settings( $connection, [ map { $_->[0] } @compared ] );
			if ( !defined($current) ) {
				System::InvAndConf::Steps::skip( $plan, 'interface', $name, 'nmcli could not show ' . $connection, 1 );
				next;
			}
			@differ = grep { ( $current->{ $_->[0] } // '' ) ne $_->[1] } @compared;
			next if !defined( $differ[0] );
			_add(
				$state, $name,
				'change the connection ' . $connection,
				[ 'nmcli', 'connection', 'modify', $connection, map { ( $_->[0], $_->[1] ) } @differ ]
			);
			push( @restored, $connection );
		} else {
			my $type = $entry->{kind} eq 'physical' ? 'ethernet' : $entry->{kind};
			_add(
				$state, $name,
				'add the connection ' . $connection,
				[
					'nmcli', 'connection', 'add', 'type', $type, 'con-name', $connection, 'ifname', $name,
					map { ( $_->[0], $_->[1] ) } grep { $_->[0] ne 'connection.interface-name' } @{$wanted}
				]
			);
		} ## end else [ if ( defined($have) ) ]
		push( @{ $plan->{rollback_paths} }, $keyfile );
		push( @up,                          $connection );
		push( @{ $plan->{touches} },        $name );
	} ## end foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces...)

	# Another profile bound to an interface the config sets up, such as
	# "Wired connection 1" or netplan's, could come up in place of its own
	# at boot, so it is kept from coming up on its own.
	my %present
		= map { $_ => 1 } grep { $config->{interfaces}{$_}{state} eq 'present' } keys( %{ $config->{interfaces} } );
	foreach my $other ( sort( keys( %{$existing} ) ) ) {
		next if index( $other, $connection_prefix ) == 0;
		my $current = connection_settings( $other, [ 'connection.interface-name', 'connection.autoconnect' ] );
		next if !defined($current);
		my $bound_to = $current->{'connection.interface-name'};
		next if !$present{$bound_to} || $current->{'connection.autoconnect'} ne 'yes';
		_add(
			$state,
			$bound_to,
			'keep ' . $other . ' from coming up on ' . $bound_to,
			[
				'nmcli', 'connection', 'modify', $existing->{$other}{uuid} // $other, 'connection.autoconnect',
				'no'
			]
		);
		push( @{ $plan->{rollback_paths} }, $existing->{$other}{file} ) if defined( $existing->{$other}{file} );
	} ## end foreach my $other ( sort( keys( %{$existing} ) ...))

	if ( !grep { defined( $_->{command} ) } @{ $state->{steps} } ) {
		System::InvAndConf::Steps::skip( $plan, 'connections', 'NetworkManager', 'already so', 0 );
		return;
	}
	foreach my $connection (@up) {
		_add( $state, $connection, 'bring ' . $connection . ' up', [ 'nmcli', 'connection', 'up', $connection ] );
	}
	push( @{ $plan->{reapply} }, [ 'nmcli', 'connection', 'reload' ] );
	my %seen;
	foreach my $connection ( grep { !$seen{$_}++ } @restored ) {
		push( @{ $plan->{reapply} }, [ 'nmcli', 'connection', 'up', $connection ] );
	}

	return;
} ## end sub plan

=head2 settings

Returns the nmcli settings a normalized config wants for an interface,
with C<connection.lldp> where LLDP goes through NetworkManager and the
interface matches, see L<System::InvAndConf::Network::Config::lldp>,
as an array ref of C<[ setting, value ]> pairs, values as nmcli shows
them, so they can be compared with L</connection_settings>. Takes the
config, the interface, its routes, and C<[ kind, name ]> of what it is a
member of, if any.

    my $wanted = settings( $config, 'bond0', \@routes );
    # [ [ 'connection.interface-name', 'bond0' ], [ '802-3-ethernet.mtu', '9000' ], [ 'bond.options', 'mode=802.3ad,miimon=100' ],
    #   [ 'ipv4.method', 'manual' ], [ 'ipv4.addresses', '192.0.2.10/24' ], ... ]

=cut

sub settings {
	my ( $config, $name, $routes, $master ) = @_;

	my $entry = $config->{interfaces}{$name};
	my @pairs = ( [ 'connection.interface-name', $name ] );
	push( @pairs, [ '802-3-ethernet.mtu', defined( $entry->{mtu} ) ? $entry->{mtu} : 'auto' ] );
	if ( $entry->{kind} eq 'bond' ) {
		push( @pairs, [ 'bond.options', 'mode=' . $entry->{mode} . ',miimon=100' ] );
	} elsif ( $entry->{kind} eq 'vlan' ) {
		push( @pairs, [ 'vlan.parent', $entry->{parent} ], [ 'vlan.id', $entry->{vlan_id} ] );
	} elsif ( $entry->{kind} eq 'bridge' ) {
		push( @pairs, [ 'bridge.stp', $entry->{stp} ? 'yes' : 'no' ] );
	}
	my $lldp = $config->{lldp};
	if (   defined($lldp)
		&& ( $lldp->{via} // '' ) eq 'NetworkManager'
		&& System::InvAndConf::Network::Config::lldp::matches( $name, $lldp->{interfaces} ) )
	{
		push( @pairs, [ 'connection.lldp', $lldp->{enabled} ? 'enable' : 'disable' ] );
	}
	if ( defined($master) ) {
		push( @pairs, [ 'connection.master', $master->[1] ], [ 'connection.slave-type', $master->[0] ] );
		return \@pairs;
	}

	my @inet    = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet' } @{ $entry->{addresses} };
	my @inet6   = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet6' } @{ $entry->{addresses} };
	my $method4 = $entry->{dhcp} ? 'auto' : defined( $inet[0] ) ? 'manual' : 'disabled';
	my $method6 = defined( $inet6[0] ) ? 'manual' : 'auto';
	push( @pairs,
		[ 'ipv4.method',    $method4 ],
		[ 'ipv4.addresses', join( ', ', @inet ) ],
		[ 'ipv4.gateway',   $entry->{gateway} // '' ] );
	push(
		@pairs,
		[
			'ipv4.routes',
			join( ', ',
				map  { _route_value($_) }
				grep { System::InvAndConf::Network::IP::cidr_family( $_->{destination} ) eq 'inet' } @{$routes} )
		]
	);
	push( @pairs,
		[ 'ipv6.method',    $method6 ],
		[ 'ipv6.addresses', join( ', ', @inet6 ) ],
		[ 'ipv6.gateway',   $entry->{gateway6} // '' ] );
	push(
		@pairs,
		[
			'ipv6.routes',
			join( ', ',
				map  { _route_value($_) }
				grep { System::InvAndConf::Network::IP::cidr_family( $_->{destination} ) eq 'inet6' } @{$routes} )
		]
	);

	return \@pairs;
} ## end sub settings

=head2 connections

Returns a hash ref of the connection names NetworkManager has to hash
refs of C<uuid>, C<type>, C<device>, and C<file>, from
C<nmcli -t -f NAME,UUID,TYPE,DEVICE,FILENAME connection show>, or
undef if nmcli fails.

    my $connections = connections();

=cut

sub connections {
	my $output = System::InvAndConf::Util::run_command( 'nmcli', '-t', '-f', 'NAME,UUID,TYPE,DEVICE,FILENAME',
		'connection', 'show' );
	return undef if !defined($output);

	return parse_connections($output);
}

=head2 parse_connections

Parses the terse C<nmcli connection show> output above, colons in
values escaped as C<\:>, into the hash ref L</connections> returns.

    parse_connections("dangernoodle-bond0:1b2c:bond:bond0:/etc/NetworkManager/system-connections/dangernoodle-bond0.nmconnection\n");

=cut

sub parse_connections {
	my ($output) = @_;

	my %connections;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		my @fields = map { s/\\:/:/gr } split( /(?<!\\):/, $line, -1 );
		next if !defined( $fields[0] ) || $fields[0] eq '';
		$connections{ $fields[0] } = {
			uuid   => $fields[1],
			type   => $fields[2],
			device => ( defined( $fields[3] ) && $fields[3] ne '' ? $fields[3] : undef ),
			file   => ( defined( $fields[4] ) && $fields[4] ne '' ? $fields[4] : undef ),
		};
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \%connections;
} ## end sub parse_connections

=head2 connection_settings

Returns a hash ref of some settings of a connection to their values as
nmcli shows them, from C<nmcli -g SETTINGS connection show NAME>, one
value per line in the order asked, C<\:> unescaped, or undef if nmcli
fails. A C<connection.lldp> of C<enable-rx> is given as C<enable>, as
that is what C<enable> sets.

    my $current = connection_settings( 'dangernoodle-bond0', [ 'ipv4.method', 'ipv4.addresses' ] );
    # { 'ipv4.method' => 'manual', 'ipv4.addresses' => '192.0.2.10/24' }

=cut

sub connection_settings {
	my ( $connection, $settings ) = @_;

	my $output = System::InvAndConf::Util::run_command( 'nmcli', '-g', join( ',', @{$settings} ),
		'connection', 'show', $connection );
	return undef if !defined($output);
	my @values = split( /\n/, $output, -1 );
	my %current;
	foreach my $index ( 0 .. $#{$settings} ) {
		my $value = $values[$index] // '';
		$value =~ s/\\:/:/g;
		$value = 'enable' if $settings->[$index] eq 'connection.lldp' && $value eq 'enable-rx';
		$current{ $settings->[$index] } = $value;
	}

	return \%current;
} ## end sub connection_settings

# _route_value
#
# A route as nmcli shows it in ipv4.routes or ipv6.routes.
#
# Args...
#   - route :: The route, with destination, gateway, and metric.
#
# Returns the value, such as '203.0.113.0/24 192.0.2.254 50'.
#
# Example...
#   _route_value( { destination => '203.0.113.0/24', gateway => '192.0.2.254' } );    # '203.0.113.0/24 192.0.2.254'
sub _route_value {
	my ($route) = @_;

	my $value = $route->{destination} . ' ' . $route->{gateway};
	$value .= ' ' . $route->{metric} if defined( $route->{metric} );
	return $value;
}

# _add
#
# Adds a command step to the planning state.
#
# Args...
#   - state :: The planning state.
#   - item :: What it is for.
#   - summary :: What it does.
#   - command :: Array ref of the command.
#
# Returns nothing.
#
# Example...
#   _add( $state, 'bond0', 'bring dangernoodle-bond0 up', [ 'nmcli', 'connection', 'up', 'dangernoodle-bond0' ] );
sub _add {
	my ( $state, $item, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'network', item => $item, summary => $summary, command => $command }
	);
	return;
}

1;
