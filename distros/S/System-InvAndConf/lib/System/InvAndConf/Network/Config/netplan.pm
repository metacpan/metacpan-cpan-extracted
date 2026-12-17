package System::InvAndConf::Network::Config::netplan;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                             qw(-no_match_vars);
use File::Basename                      qw(basename);
use File::Slurp                         qw(read_file);
use System::InvAndConf::Network::Config qw();
use System::InvAndConf::Steps           qw();
use System::InvAndConf::Util            qw();

=head1 NAME

System::InvAndConf::Network::Config::netplan - setting a Linux host's network up through netplan

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the netplan files are, the one this module owns,
# 60-NAME.yaml with NAME from System::InvAndConf::Util::tool_name, and the
# others, checked for interfaces they set up.
our $NETPLAN_DIR = '/etc/netplan';

=head1 DESCRIPTION

The netplan backend of L<System::InvAndConf::Network::Config>. Every interface in
the config goes in one file, C</etc/netplan/60-NAME.yaml>, NAME being
L<System::InvAndConf::Util/tool_name>,
written whole each time and mode 0600, as netplan wants. Then
C<netplan generate> to check it, which fails the apply and puts the file
back if netplan does not like it, and C<netplan apply>. Other netplan
files are left alone. An interface one of them also sets up is refused,
as netplan would merge the two, such as a static address over
cloud-init's C<dhcp4: true>.

An absent bond, vlan, or bridge is left out of the file and deleted
with C<ip link delete> if it is there. An absent physical interface is
left out, so it gets what the other files say, or nothing.

A member of a bond or bridge, or the parent of a vlan, with no entry of
its own is listed under C<ethernets> with nothing set, as netplan needs
it defined. A route
without an interface is put on the one whose address covers its
gateway, and fails if none does. Gateways are routes to C<default>.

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

	# the one netplan file this module owns
	my $netplan_file = $NETPLAN_DIR . '/60-' . System::InvAndConf::Util::tool_name() . '.yaml';

	# what other netplan files set up, which this one may not
	my %elsewhere;
	foreach my $file ( sort( glob( System::InvAndConf::Util::root_path($NETPLAN_DIR) . '/*.yaml' ) ) ) {
		next if basename($file) eq basename($netplan_file);
		my $text = read_file( $file, binmode => ':raw', err_mode => 'quiet' ) // '';
		foreach my $name ( yaml_interfaces($text) ) {
			$elsewhere{$name} //= $NETPLAN_DIR . '/' . basename($file);
		}
	}
	my %rendered = %{ $config->{interfaces} };
	foreach my $name ( sort( keys(%rendered) ) ) {
		next if $rendered{$name}{state} ne 'present';
		next if !defined( $elsewhere{$name} );
		System::InvAndConf::Steps::skip( $plan, 'interface', $name, 'also set up in ' . $elsewhere{$name}, 1 );
		delete( $rendered{$name} );
	}

	my $content  = render( { %{$config}, interfaces => \%rendered }, $state );
	my $original = System::InvAndConf::Util::read_raw($netplan_file);
	my $changed  = !defined($original) || $original ne $content;

	my @delete;
	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'absent';
		next if $entry->{kind} eq 'physical';
		next if !defined( $live{$name} );
		push( @delete, $name );
	}

	if ( !$changed && !defined( $delete[0] ) ) {
		System::InvAndConf::Steps::skip( $plan, 'file', $netplan_file, 'already so', 0 );
		return;
	}

	if ($changed) {
		my %extra = (
			kind    => 'netplan',
			item    => $netplan_file,
			mode    => oct('0600'),
			summary => 'write the interfaces to ' . $netplan_file,
		);
		push(
			@{ $state->{steps} },
			map { +{ %{$_}, %extra } } System::InvAndConf::Steps::file_step(
				path    => $netplan_file,
				current => $original,
				content => $content
			)
		);
		push( @{ $plan->{rollback_paths} }, $netplan_file );
		_add( $state, 'netplan', 'check the netplan files', [ 'netplan', 'generate' ] );
		# the file put back if it fails, so a bad one is not there for the next boot
		$state->{steps}[-1]{check} = 1;
	} ## end if ($changed)
	foreach my $name (@delete) {
		_add( $state, $name, 'delete ' . $name, [ 'ip', 'link', 'delete', $name ] );
	}
	if ($changed) {
		_add( $state, 'netplan', 'apply the netplan files', [ 'netplan', 'apply' ] );
	}
	foreach my $name ( keys( %{ $config->{interfaces} } ) ) {
		push( @{ $plan->{touches} }, $name );
	}
	push( @{ $plan->{reapply} }, [ 'netplan', 'generate' ], [ 'netplan', 'apply' ] );

	return;
} ## end sub plan

=head2 yaml_interfaces

Returns the names of the interfaces a netplan file sets up, those under
its C<ethernets>, C<bonds>, C<vlans>, C<bridges>, C<wifis>, C<tunnels>,
and C<vrfs>, going by indentation, as netplan files are block YAML.
Flow style sections, C<ethernets: {...}>, are not read.

    yaml_interfaces("network:\n  ethernets:\n    eth0:\n      dhcp4: true\n");    # ( 'eth0' )

=cut

sub yaml_interfaces {
	my ($text) = @_;

	my @names;
	# the indent of the section being read, and of its first key, the
	# interfaces being the keys at that indent
	my ( $section_indent, $name_indent );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:#|\z)/;
		my ($indent) = $line =~ /\A( *)/;
		$indent = length($indent);
		if ( $line =~ /\A\s*(?:ethernets|bonds|vlans|bridges|wifis|tunnels|vrfs)\s*:\s*\z/ ) {
			( $section_indent, $name_indent ) = ( $indent, undef );
			next;
		}
		next if !defined($section_indent);
		if ( $indent <= $section_indent ) {
			$section_indent = undef;
			next;
		}
		$name_indent //= $indent;
		next if $indent != $name_indent;
		if ( $line =~ /\A\s*["']?([^"':\s]+)["']?\s*:/ ) {
			push( @names, $1 );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return @names;
} ## end sub yaml_interfaces

=head2 render

Returns the netplan YAML for a normalized config, the interfaces by
section, C<ethernets>, C<bonds>, C<vlans>, and C<bridges>, each sorted
by name, absent ones left out. Takes the planning state too, to note a
route that has no interface as skipped.

    my $yaml = render( $config, $state );

=cut

sub render {
	my ( $config, $state ) = @_;

	my %sections   = ( ethernets => {}, bonds => {}, vlans => {}, bridges => {} );
	my %section_of = ( physical  => 'ethernets', bond => 'bonds', vlan => 'vlans', bridge => 'bridges' );
	my %routes_of;
	my $number = 0;
	foreach my $route ( @{ $config->{routes} } ) {
		$number++;
		my $interface = System::InvAndConf::Network::Config::route_interface( $config, $route );
		if ( !defined($interface) || ( $config->{interfaces}{$interface}{state} // 'absent' ) ne 'present' ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'route', $route->{destination},
				'no interface in the config covers its gateway', 1 )
				if defined($state);
			next;
		}
		push(
			@{ $routes_of{$interface} },
			{ to => $route->{destination}, via => $route->{gateway}, metric => $route->{metric} }
		);
	} ## end foreach my $route ( @{ $config->{routes} } )

	foreach my $name ( keys( %{ $config->{interfaces} } ) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		my %item;
		$item{dhcp4}     = 1                   if $entry->{dhcp};
		$item{mtu}       = $entry->{mtu}       if defined( $entry->{mtu} );
		$item{addresses} = $entry->{addresses} if defined( $entry->{addresses}[0] );
		my @routes;
		push( @routes, { to => 'default', via => $entry->{gateway} } )  if defined( $entry->{gateway} );
		push( @routes, { to => 'default', via => $entry->{gateway6} } ) if defined( $entry->{gateway6} );
		push( @routes, @{ $routes_of{$name} // [] } );
		$item{routes} = \@routes if defined( $routes[0] );

		if ( $entry->{kind} eq 'bond' ) {
			$item{interfaces} = $entry->{members};
			$item{parameters} = { mode => $entry->{mode} };
		} elsif ( $entry->{kind} eq 'bridge' ) {
			$item{interfaces} = $entry->{members};
			$item{parameters} = { stp => $entry->{stp} ? 'true' : 'false' };
		} elsif ( $entry->{kind} eq 'vlan' ) {
			$item{id}   = $entry->{vlan_id};
			$item{link} = $entry->{parent};
			if ( !defined( $config->{interfaces}{ $entry->{parent} } ) ) {
				$sections{ethernets}{ $entry->{parent} } //= {};
			}
		}
		$sections{ $section_of{ $entry->{kind} } }{$name} = \%item;
		foreach my $member ( @{ $entry->{members} } ) {
			$sections{ethernets}{$member} //= {} if !defined( $config->{interfaces}{$member} );
		}
	} ## end foreach my $name ( keys( %{ $config->{interfaces...}}))

	my $yaml = System::InvAndConf::Util::managed_header('#') . "\nnetwork:\n  version: 2\n";
	foreach my $section (qw(ethernets bonds vlans bridges)) {
		my $items = $sections{$section};
		next if !%{$items};
		$yaml .= '  ' . $section . ":\n";
		foreach my $name ( sort( keys( %{$items} ) ) ) {
			my $item = $items->{$name};
			if ( !%{$item} ) {
				$yaml .= '    ' . $name . ": {}\n";
				next;
			}
			$yaml .= '    ' . $name . ":\n";
			foreach my $key (qw(interfaces id link parameters dhcp4 mtu addresses routes)) {
				next if !defined( $item->{$key} );
				my $value = $item->{$key};
				if ( $key eq 'parameters' ) {
					$yaml .= "      parameters:\n";
					foreach my $parameter ( sort( keys( %{$value} ) ) ) {
						$yaml .= '        ' . $parameter . ': ' . $value->{$parameter} . "\n";
					}
				} elsif ( $key eq 'routes' ) {
					$yaml .= "      routes:\n";
					foreach my $route ( @{$value} ) {
						$yaml .= '        - to: ' . _scalar( $route->{to} ) . "\n";
						$yaml .= '          via: ' . _scalar( $route->{via} ) . "\n";
						$yaml .= '          metric: ' . $route->{metric} . "\n" if defined( $route->{metric} );
					}
				} elsif ( ref($value) eq 'ARRAY' ) {
					$yaml .= '      ' . $key . ': [' . join( ', ', map { _scalar($_) } @{$value} ) . "]\n";
				} elsif ( $key eq 'dhcp4' ) {
					$yaml .= "      dhcp4: true\n";
				} else {
					$yaml .= '      ' . $key . ': ' . _scalar($value) . "\n";
				}
			} ## end foreach my $key (qw(interfaces id link parameters dhcp4 mtu addresses routes))
		} ## end foreach my $name ( sort( keys( %{$items} ) ) )
	} ## end foreach my $section (qw(ethernets bonds vlans bridges))

	return $yaml;
} ## end sub render

# _scalar
#
# A value as YAML, numbers bare and anything with a colon or that YAML
# might read as something else quoted.
#
# Args...
#   - value :: The value.
#
# Returns it as YAML.
#
# Example...
#   _scalar('2001:db8::10/64');    # '"2001:db8::10/64"'
sub _scalar {
	my ($value) = @_;

	return $value if $value =~ /\A[0-9]+\z/;
	return $value if $value =~ /\A[A-Za-z0-9][A-Za-z0-9._\/-]*\z/ && $value !~ /\A(?:true|false|null|yes|no|on|off)\z/i;
	( my $quoted = $value ) =~ s/(["\\])/\\$1/g;
	return '"' . $quoted . '"';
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
#   _add( $state, 'netplan', 'apply the netplan files', [ 'netplan', 'apply' ] );
sub _add {
	my ( $state, $item, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'network', item => $item, summary => $summary, command => $command }
	);
	return;
}

1;
