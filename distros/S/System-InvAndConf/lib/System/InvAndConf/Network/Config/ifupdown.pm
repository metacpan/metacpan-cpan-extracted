package System::InvAndConf::Network::Config::ifupdown;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                             qw(-no_match_vars);
use File::Basename                      qw(basename);
use File::Slurp                         qw(read_file);
use System::InvAndConf::Network::Config qw();
use System::InvAndConf::Network::IP     qw();
use System::InvAndConf::Steps           qw();
use System::InvAndConf::Util            qw();

=head1 NAME

System::InvAndConf::Network::Config::ifupdown - setting a Debian host's network up through /etc/network/interfaces

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The main file, and the dir of the one file this module owns, named by
# System::InvAndConf::Util::tool_name.
our $INTERFACES     = '/etc/network/interfaces';
our $INTERFACES_DIR = '/etc/network/interfaces.d';

=head1 DESCRIPTION

The ifupdown backend of L<System::InvAndConf::Network::Config>, for Debian and its
kin without netplan or NetworkManager. Every interface in the config
goes in one file, C</etc/network/interfaces.d/NAME>, NAME being
L<System::InvAndConf::Util/tool_name>, as C<auto>
and C<iface> stanzas, written whole each time. An absent interface that is
there is first taken down with C<ifdown --force>, while its stanza is
still there, and a bond, vlan, or bridge deleted with C<ip link delete>.
The files are then checked with C<ifup --no-act --all>, put back if it
fails, and C<ifdown --force> and C<ifup> run for each interface whose
stanzas changed, members first.

The main file, C</etc/network/interfaces>, is taken over only where it
has to be. An interface the config names that has stanzas there, as the
one the installer set up does, has its C<auto>, C<allow-hotplug>, and
C<iface> stanzas removed from it, so the owned file is the one place it
is set up, and every other line is left as it is. A C<source> line for
the owned file is added to its end if nothing there sources it. An
interface taken over is restarted on that first run, as its stanza
moved, even if what it says did not change.

An interface that also has a stanza in another file under
C<interfaces.d> is refused, as that is a file someone else owns, and
ifupdown would set it up twice.

- physical :: C<iface NAME inet static> with C<address> and C<gateway>,
or C<inet dhcp>, and C<inet6 static> for IPv6. A gateway with dhcp, or
without an IPv4 address, is an C<up ip route replace default> line. More addresses of a
family are C<up ip addr add> lines. A member of a bond is C<inet manual>
with C<bond-master>, and of a bridge C<inet manual>.

- bond :: C<bond-slaves>, C<bond-mode>, and C<bond-miimon 100>. Needs
the ifenslave package.

- vlan :: C<vlan-raw-device>. Needs the vlan package for names not of
the C<PARENT.ID> form.

- bridge :: C<bridge_ports> and C<bridge_stp>. Needs bridge-utils.

- routes :: C<up ip route add> and C<down ip route del> lines on the
interface that covers the gateway.

- arp, description :: C<up ip link set> lines, so they come back with
the interface. Link settings go through L<System::InvAndConf::Network::Config::link>.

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

	# the one file this module owns
	my $interfaces_file = $INTERFACES_DIR . '/' . System::InvAndConf::Util::tool_name();

	# Interfaces set up elsewhere, which would be set up twice.
	# Interfaces set up in the main file are taken over, those in other
	# files under interfaces.d are someone else's and refused.
	my $main    = System::InvAndConf::Util::read_raw($INTERFACES);
	my %in_main = map { $_ => 1 } keys( %{ parse_stanzas( $main // '' ) } );
	my %elsewhere;
	foreach my $file (
		grep { $_ ne System::InvAndConf::Util::root_path($interfaces_file) }
		sort( glob( System::InvAndConf::Util::root_path($INTERFACES_DIR) . '/*' ) )
		)
	{
		my $text = read_file( $file, binmode => ':raw', err_mode => 'quiet' ) // '';
		foreach my $name ( keys( %{ parse_stanzas($text) } ) ) {
			$elsewhere{$name} = $INTERFACES_DIR . '/' . basename($file);
		}
	} ## end foreach my $file ( grep { $_ ne System::InvAndConf::Util::root_path...})
	my @names;
	my @takeover;
	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		push( @takeover, $name ) if $in_main{$name};
		if ( defined( $elsewhere{$name} ) && $config->{interfaces}{$name}{state} eq 'present' ) {
			System::InvAndConf::Steps::skip( $plan, 'interface', $name, 'also set up in ' . $elsewhere{$name}, 1 );
			next;
		}
		push( @names, $name );
	}

	my $content  = render( $config, $state, \@names );
	my $original = System::InvAndConf::Util::read_raw($interfaces_file);
	my $before = parse_stanzas( $original // '' );
	my $after  = parse_stanzas($content);

	my @changed;
	my @delete;
	my @down;
	foreach my $name (@names) {
		my $entry = $config->{interfaces}{$name};
		if ( $entry->{state} eq 'absent' ) {
			if ( defined( $live{$name} ) ) {
				push( @down,   $name );
				push( @delete, $name ) if $entry->{kind} ne 'physical';
			}
			next;
		}
		push( @changed, $name ) if $in_main{$name} || ( $before->{$name} // '' ) ne ( $after->{$name} // '' );
	} ## end foreach my $name (@names)
	# A member whose stanza is unchanged still goes down and up with its bond.
	my %restart = map { $_ => 1 } @changed;
	foreach my $name (@names) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		if ( $restart{$name} ) {
			$restart{$_} = 1 foreach grep { defined( $config->{interfaces}{$_} ) } @{ $entry->{members} };
		}
	}
	my @restart = grep { $restart{$_} } @names;

	my $main_content = remove_stanzas( $main // '', \@takeover );
	if ( !sources_file( $main_content, $interfaces_file ) ) {
		$main_content .= "\n" if $main_content ne '' && $main_content !~ /\n\z/;
		$main_content .= "source " . $interfaces_file . "\n";
	}
	my $main_same = $main_content eq ( $main // '' );
	my $file_same = defined($original) && $original eq $content;
	if ( $file_same && $main_same && !defined( $down[0] ) ) {
		System::InvAndConf::Steps::skip( $plan, 'file', $interfaces_file, 'already so', 0 );
		return;
	}

	# Absent ones go down first, while their stanzas are still there, as
	# ifdown refuses an interface it no longer finds.
	foreach my $name (@down) {
		_add( $state, $name, 'take ' . $name . ' down', [ 'ifdown', '--force', $name ] );
	}
	foreach my $name (@delete) {
		_add( $state, $name, 'delete ' . $name, [ 'ip', 'link', 'delete', $name ] );
	}
	if ( !$main_same ) {
		my $summary = 'source ' . $interfaces_file . ' from ' . $INTERFACES;
		if ( defined( $takeover[0] ) ) {
			$summary = 'take ' . join( ', ', @takeover ) . ' over from ' . $INTERFACES;
		}
		push( @{ $state->{steps} },
			map { +{ %{$_}, kind => 'interfaces', item => $INTERFACES, summary => $summary } }
				System::InvAndConf::Steps::file_step( path => $INTERFACES, current => $main, content => $main_content )
		);
		push( @{ $plan->{rollback_paths} }, $INTERFACES );
	} ## end if ( !$main_same )
	if ( !$file_same ) {
		my %extra = (
			kind    => 'interfaces',
			item    => $interfaces_file,
			summary => 'write the interfaces to ' . $interfaces_file
		);
		push(
			@{ $state->{steps} },
			map { +{ %{$_}, %extra } } System::InvAndConf::Steps::file_step(
				path    => $interfaces_file,
				current => $original,
				content => $content
			)
		);
		push( @{ $plan->{rollback_paths} }, $interfaces_file );
	} ## end if ( !$file_same )
	if ( !$main_same || !$file_same ) {
		push(
			@{ $state->{steps} },
			{
				name    => 'ifup',
				kind    => 'network',
				item    => $INTERFACES,
				summary => 'check the interfaces files',
				command => [ 'ifup', '--no-act', '--all' ],
				check   => 1,
			}
		);
	}
	foreach my $name ( reverse(@restart) ) {
		next if !defined( $live{$name} );
		_add( $state, $name, 'take ' . $name . ' down', [ 'ifdown', '--force', $name ] );
	}
	foreach my $name (@restart) {
		_add( $state, $name, 'bring ' . $name . ' up', [ 'ifup', $name ] );
	}
	push( @{ $plan->{touches} }, @restart, @down );
	push( @{ $plan->{reapply} }, map { [ 'ifdown', '--force', $_ ] } reverse(@restart) );
	push( @{ $plan->{reapply} }, map { [ 'ifup',   $_ ] } @restart );

	return;
} ## end sub plan

=head2 render

Returns the interfaces file text for a normalized config, a stanza per
interface in the order given, absent ones left out. Takes the planning
state too, to note a route that has no interface as skipped, and the
names to render, all present ones if not given.

    my $text = render( $config, $state );

=cut

sub render {
	my ( $config, $state, $names ) = @_;

	$names //= [ System::InvAndConf::Network::Config::ordered_interfaces($config) ];
	my %routes_of;
	foreach my $route ( @{ $config->{routes} } ) {
		my $interface = System::InvAndConf::Network::Config::route_interface( $config, $route );
		if ( !defined($interface) || ( $config->{interfaces}{$interface}{state} // 'absent' ) ne 'present' ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'route', $route->{destination},
				'no interface in the config covers its gateway', 1 )
				if defined($state);
			next;
		}
		push( @{ $routes_of{$interface} }, $route );
	} ## end foreach my $route ( @{ $config->{routes} } )
	my %master_of;
	foreach my $name ( keys( %{ $config->{interfaces} } ) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		foreach my $member ( @{ $entry->{members} } ) {
			$master_of{$member} = [ $entry->{kind}, $name ];
		}
	}

	my $text = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $name ( @{$names} ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		my @inet  = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet' } @{ $entry->{addresses} };
		my @inet6 = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet6' } @{ $entry->{addresses} };
		my @common;
		push( @common, 'mtu ' . $entry->{mtu} ) if defined( $entry->{mtu} );
		if ( $entry->{kind} eq 'bond' ) {
			push( @common,
				'bond-slaves ' . join( ' ', @{ $entry->{members} } ),
				'bond-mode ' . $entry->{mode},
				'bond-miimon 100' );
		} elsif ( $entry->{kind} eq 'bridge' ) {
			push( @common,
				'bridge_ports ' . join( ' ', @{ $entry->{members} } ),
				'bridge_stp ' . ( $entry->{stp} ? 'on' : 'off' ) );
		} elsif ( $entry->{kind} eq 'vlan' ) {
			push( @common, 'vlan-raw-device ' . $entry->{parent} );
		}
		my $master = $master_of{$name};
		if ( defined($master) && $master->[0] eq 'bond' ) {
			push( @common, 'bond-master ' . $master->[1] );
		}
		if ( defined( $entry->{arp} ) ) {
			push( @common, 'up ip link set dev ' . $name . ' arp ' . ( $entry->{arp} ? 'on' : 'off' ) );
		}
		if ( defined( $entry->{description} ) ) {
			push( @common, 'up ip link set dev ' . $name . ' alias "' . $entry->{description} . '"' );
		}
		my @routes = @{ $routes_of{$name} // [] };

		$text .= "\nauto " . $name . "\n";
		my $method = 'manual';
		if ( $entry->{dhcp} ) {
			$method = 'dhcp';
		} elsif ( defined( $inet[0] ) ) {
			$method = 'static';
		}
		$text .= 'iface ' . $name . ' inet ' . $method . "\n";
		if ( $method eq 'static' ) {
			$text .= '    address ' . shift(@inet) . "\n";
			$text .= '    gateway ' . $entry->{gateway} . "\n" if defined( $entry->{gateway} );
		} elsif ( defined( $entry->{gateway} ) ) {
			# ifupdown takes gateway only for static, so for dhcp or manual the
			# default route is set after, over what DHCP gave
			$text .= '    up ip route replace default via ' . $entry->{gateway} . ' dev ' . $name . "\n";
			$text .= '    down ip route del default via ' . $entry->{gateway} . ' dev ' . $name . "\n";
		}
		foreach my $line (@common) {
			$text .= '    ' . $line . "\n";
		}
		foreach my $address (@inet) {
			$text .= '    up ip addr add ' . $address . ' dev ' . $name . "\n";
			$text .= '    down ip addr del ' . $address . ' dev ' . $name . "\n";
		}
		foreach
			my $route ( grep { System::InvAndConf::Network::IP::cidr_family( $_->{destination} ) eq 'inet' } @routes )
		{
			$text .= '    up ip route add ' . _route_args( $route, $name ) . "\n";
			$text .= '    down ip route del ' . _route_args( $route, $name ) . "\n";
		}
		if ( defined( $inet6[0] ) || defined( $entry->{gateway6} ) ) {
			$text .= 'iface ' . $name . " inet6 static\n";
			$text .= '    address ' . shift(@inet6) . "\n"      if defined( $inet6[0] );
			$text .= '    gateway ' . $entry->{gateway6} . "\n" if defined( $entry->{gateway6} );
			foreach my $address (@inet6) {
				$text .= '    up ip -6 addr add ' . $address . ' dev ' . $name . "\n";
				$text .= '    down ip -6 addr del ' . $address . ' dev ' . $name . "\n";
			}
			foreach
				my $route ( grep { System::InvAndConf::Network::IP::cidr_family( $_->{destination} ) eq 'inet6' }
					@routes )
			{
				$text .= '    up ip -6 route add ' . _route_args( $route, $name ) . "\n";
				$text .= '    down ip -6 route del ' . _route_args( $route, $name ) . "\n";
			}
		} ## end if ( defined( $inet6[0] ) || defined( $entry...))
	} ## end foreach my $name ( @{$names} )

	return $text;
} ## end sub render

=head2 parse_stanzas

Parses interfaces file text into a hash ref of interface names to the
text of their C<auto>, C<allow-hotplug>, and C<iface> stanzas, each
with the lines up to the next stanza, for telling which changed and
which are there. An C<auto> or C<allow-> line naming several interfaces
counts for each. Comments and C<source> and C<mapping> lines are left
out.

    my $stanzas = parse_stanzas($text);
    # { eth0 => "auto eth0\niface eth0 inet dhcp\n" }

=cut

sub parse_stanzas {
	my ($text) = @_;

	my %stanzas;
	my $current;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:#|\z)/;
		if ( $line =~ /\A(?:auto|allow-\S+)\s+(.+?)\s*\z/ ) {
			# Such as "auto eth0 eth1", one line for each.
			my @listed = split( /\s+/, $1 );
			foreach my $name (@listed) {
				$stanzas{$name} .= $line . "\n";
			}
			$current = undef;
			next;
		}
		if ( $line =~ /\Aiface\s+(\S+)/ ) {
			$current = $1;
		} elsif ( $line =~ /\A\S/ ) {
			# source, mapping, and the like.
			$current = undef;
			next;
		}
		next if !defined($current);
		$stanzas{$current} .= $line . "\n";
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%stanzas;
} ## end sub parse_stanzas

=head2 remove_stanzas

Returns interfaces file text with the C<auto>, C<allow-hotplug>, and
C<iface> stanzas of some interfaces removed, an C<iface> stanza with
every line indented under it, blank lines in it too, as ifupdown
reads on past them, and the rest of the text as it was. An
C<auto> or C<allow-> line naming several interfaces keeps the others.

    remove_stanzas( "auto lo eth0\niface lo inet loopback\niface eth0 inet dhcp\n    mtu 9000\n", ['eth0'] );
    # "auto lo\niface lo inet loopback\n"

=cut

sub remove_stanzas {
	my ( $text, $names ) = @_;

	my %remove = map { $_ => 1 } @{ $names // [] };
	return $text if !%remove;
	my @kept;
	my $dropping = 0;
	# blank lines met while dropping, kept only if what follows is not
	# still the dropped stanza, as ifupdown reads on past a blank line
	my @held_blanks;
	foreach my $line ( split( /\n/, $text // '', -1 ) ) {
		if ( $dropping && $line =~ /\A\s*\z/ ) {
			push( @held_blanks, $line );
			next;
		}
		if ( $dropping && $line =~ /\A\s/ ) {
			@held_blanks = ();
			next;
		}
		push( @kept, @held_blanks );
		@held_blanks = ();
		if ( $line =~ /\A((?:auto|allow-\S+)\s+)(.+?)(\s*)\z/ ) {
			my ( $keyword, $listed, $end ) = ( $1, $2, $3 );
			my @left = grep { !$remove{$_} } split( /\s+/, $listed );
			$dropping = 0;
			next if !defined( $left[0] );
			push( @kept, $keyword . join( ' ', @left ) . $end );
			next;
		}
		if ( $line =~ /\Aiface\s+(\S+)/ ) {
			$dropping = $remove{$1} ? 1 : 0;
			next if $dropping;
		} elsif ( $line =~ /\A\S/ ) {
			$dropping = 0;
		}
		push( @kept, $line );
	} ## end foreach my $line ( split( /\n/, $text // '', -1...))
	push( @kept, @held_blanks );

	return join( "\n", @kept );
} ## end sub remove_stanzas

=head2 sources_file

Returns 1 if interfaces file text has a C<source> or C<source-directory>
line covering a file, by its path, its directory, or a glob, else 0.

    sources_file( "source /etc/network/interfaces.d/*\n", '/etc/network/interfaces.d/dangernoodle' );    # 1

=cut

sub sources_file {
	my ( $text, $file ) = @_;

	my $dir = $file;
	$dir =~ s{/[^/]+\z}{};
	# A relative path is from the main file's directory.
	my $base = $INTERFACES;
	$base =~ s{/[^/]+\z}{};
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*source(-directory)?\s+(\S+)/;
		my ( $directory, $pattern ) = ( $1, $2 );
		$pattern = $base . '/' . $pattern if $pattern !~ m{\A/};
		if ($directory) {
			$pattern =~ s{/\z}{};
			return 1 if $pattern eq $dir;
			next;
		}
		return 1 if $pattern eq $file;
		( my $regex = quotemeta($pattern) ) =~ s/\\\*/[^\/]*/g;
		return 1 if $file =~ /\A$regex\z/;
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return 0;
} ## end sub sources_file

# _route_args
#
# The ip route args for a route, for up and down lines.
#
# Args...
#   - route :: The route, with destination, gateway, and metric.
#   - interface :: The interface it goes out.
#
# Returns the args as a string.
#
# Example...
#   _route_args( { destination => '203.0.113.0/24', gateway => '192.0.2.254', metric => 50 }, 'bond0' );
#   # '203.0.113.0/24 via 192.0.2.254 dev bond0 metric 50'
sub _route_args {
	my ( $route, $interface ) = @_;

	my $args = $route->{destination} . ' via ' . $route->{gateway} . ' dev ' . $interface;
	$args .= ' metric ' . $route->{metric} if defined( $route->{metric} );
	return $args;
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
#   _add( $state, 'bond0', 'bring bond0 up', [ 'ifup', 'bond0' ] );
sub _add {
	my ( $state, $item, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'network', item => $item, summary => $summary, command => $command }
	);
	return;
}

1;
