package System::InvAndConf::Network::Inventory::DHCPServer;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                     qw(-no_match_vars);
use System::InvAndConf::Network::IP                             qw();
use System::InvAndConf::Network::Inventory::DHCPServer::ISC     qw();
use System::InvAndConf::Network::Inventory::DHCPServer::Kea     qw();
use System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq qw();

=head1 NAME

System::InvAndConf::Network::Inventory::DHCPServer - the scopes, reservations, and leases of ISC dhcpd, Kea, and dnsmasq

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The daemons read, each a module with a collect method giving scopes,
# reservations, and leases.
our @DAEMONS = (
	'System::InvAndConf::Network::Inventory::DHCPServer::ISC',
	'System::InvAndConf::Network::Inventory::DHCPServer::Kea',
	'System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq',
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::DHCPServer;

    my $dhcp = System::InvAndConf::Network::Inventory::DHCPServer->collect;
    # { scopes => [ ... ], reservations => [ ... ], leases => [ ... ] }

=head1 DESCRIPTION

What the DHCP servers on a host hand out, as C<network.dhcp_server> of
the report, read from their config and lease files, so it works whether
or not the daemon is running. Whether it runs is in Services. See
L<System::InvAndConf::Network::Inventory::DHCPServer::ISC>,
L<System::InvAndConf::Network::Inventory::DHCPServer::Kea>, and
L<System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq> for
where each is read from.

Secrets are never returned. ISC dhcpd's C<key> blocks are skipped as
they are parsed, and only the fields below are kept from Kea's config,
so its database passwords and control agent auth go no further.

Leases are only those active now, and carry no times, as those change
on every renewal. They are for telling which device has, or had, which
address, by MAC, client ID, and hostname.

=head1 METHODS

=head2 collect

Returns a hash ref of three array refs...

- scopes :: One per subnet or range handed out from, sorted by
C<daemon>, C<subnet>, and C<ranges>...

=over 4

- daemon :: C<isc-dhcpd>, C<kea>, or C<dnsmasq>.

- family :: C<inet> or C<inet6>.

- subnet :: Such as C<192.0.2.0/24>, or undef where it is not known,
as for a dnsmasq range without a netmask.

- interface :: The interface it is served on, comma separated if
several, or undef if not said.

- ranges :: The dynamic ranges as C<first-last>, comma separated,
undef if none, as for a subnet only of reservations.

- routers, dns_servers :: Comma separated, undef if not set.

- domain :: The domain name, or for IPv6 the search list, comma
separated, undef if not set.

- lease_time, max_lease_time :: In seconds, undef if not set and the
daemon's default is used.

- failover :: The failover or HA peer, its address if known, else its
name, undef if none.

- name :: The shared network, Kea subnet, or libvirt network it is a
part of, undef if none.

- source :: The file it is from.

- managed_by :: C<libvirt> for a libvirt network's dnsmasq, else
undef.

=back

- reservations :: The static hosts, sorted by C<daemon>, C<ip>, and
C<mac>...

=over 4

- daemon, family :: As above.

- name :: The ISC host block's name, else the hostname given.

- mac :: Lower cased, or undef if reserved by client ID.

- client_id :: The client ID or DUID, lower cased, else undef.

- ip :: The reserved address, or undef for one that only sets a name
or options.

- scope :: The subnet of the scope it is in, else undef.

- source :: The file it is from.

=back

- leases :: Active leases, sorted by C<daemon> and C<ip>...

=over 4

- daemon, family :: As above.

- ip :: The leased address.

- mac :: Lower cased, undef if not known, as for most IPv6 ones.

- client_id :: Kea's and dnsmasq's client ID or DUID, lower cased,
else undef.

- hostname :: What the client called itself, else undef.

- scope :: The subnet of the scope it is in, else undef.

=back

Takes C<now>, the time in seconds since the epoch leases are active at,
for tests. Default :: time

    my $dhcp = System::InvAndConf::Network::Inventory::DHCPServer->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $now  = $opts{now} // time;
	my %dhcp = ( scopes => [], reservations => [], leases => [] );
	foreach my $daemon (@DAEMONS) {
		my $found = $daemon->collect( now => $now );
		foreach my $list ( keys(%dhcp) ) {
			push( @{ $dhcp{$list} }, @{ $found->{$list} } );
		}
	}

	# the subnet of each reservation and lease not already known
	foreach my $item ( @{ $dhcp{reservations} }, @{ $dhcp{leases} } ) {
		next if defined( $item->{scope} ) || !defined( $item->{ip} );
		my ($scope) = grep {
			$_->{daemon} eq $item->{daemon}
				&& System::InvAndConf::Network::IP::in_subnet( $item->{ip}, $_->{subnet} )
		} @{ $dhcp{scopes} };
		$item->{scope} = $scope->{subnet} if defined($scope);
	}

	$dhcp{scopes} = [
		sort {
				   $a->{daemon} cmp $b->{daemon}
				|| ( $a->{subnet} // '' ) cmp( $b->{subnet} // '' )
				|| ( $a->{ranges} // '' ) cmp( $b->{ranges} // '' )
		} @{ $dhcp{scopes} }
	];
	$dhcp{reservations} = [
		sort {
				   $a->{daemon} cmp $b->{daemon}
				|| ( $a->{ip}  // '' ) cmp( $b->{ip}  // '' )
				|| ( $a->{mac} // '' ) cmp( $b->{mac} // '' )
		} @{ $dhcp{reservations} }
	];
	$dhcp{leases} = [ sort { $a->{daemon} cmp $b->{daemon} || $a->{ip} cmp $b->{ip} } @{ $dhcp{leases} } ];

	return \%dhcp;
} ## end sub collect

1;
