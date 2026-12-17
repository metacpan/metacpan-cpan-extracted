package System::InvAndConf::Network::Inventory::ARP::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::ARP;

=head1 NAME

System::InvAndConf::Network::Inventory::ARP::backends::Linux - the Linux neighbor cache

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<ip -j neigh show>, which lists both families. Proxy entries,
from C<ip neigh show proxy>, are not neighbors, so are not listed.

=head1 METHODS

=head2 collect

Returns an array ref of entries, see
L<System::InvAndConf::Network::Inventory::ARP>. Dies if ip fails or is
missing, or its output is not what is expected.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $json = System::InvAndConf::Util::run_command( 'ip', '-j', 'neigh', 'show' );
	die( 'ip -j neigh show failed' . "\n" ) if !defined($json);

	return System::InvAndConf::Network::Inventory::ARP->sort_entries( parse_ip_neigh_json($json) );
}

=head2 parse_ip_neigh_json

Parses C<ip -j neigh show> output into entries, unsorted. The family is
C<inet6> if the address has a C<:>. When ip gives more than one state,
the first is used. ip marks a router with a C<router> key whose value is
null, so having the key at all makes C<router> 1. Dies if it is not
valid JSON or not an array.

    my $entries = parse_ip_neigh_json(
        '[{"dst":"fe80::1","dev":"eth0","lladdr":"00:00:5E:00:53:01","router":null,"state":["STALE"]}]');
    # [ { family => 'inet6', address => 'fe80::1', mac => '00:00:5e:00:53:01', interface => 'eth0',
    #     state => 'stale', permanent => 0, router => 1 } ]

=cut

sub parse_ip_neigh_json {
	my ($json) = @_;

	my $neighbors = JSON->new->decode($json);
	die( 'ip -j neigh show did not return an array' . "\n" ) if ref($neighbors) ne 'ARRAY';

	my @entries;
	foreach my $neighbor ( @{$neighbors} ) {
		next if ref($neighbor) ne 'HASH';
		next if !defined( $neighbor->{dst} ) || !defined( $neighbor->{dev} );

		my $state;
		if ( ref( $neighbor->{state} ) eq 'ARRAY' && defined( $neighbor->{state}[0] ) ) {
			$state = lc( $neighbor->{state}[0] );
		}
		my $mac;
		if ( defined( $neighbor->{lladdr} ) ) {
			$mac = lc( $neighbor->{lladdr} );
		}

		push(
			@entries,
			{
				family    => $neighbor->{dst} =~ /:/ ? 'inet6' : 'inet',
				address   => lc( $neighbor->{dst} ),
				mac       => $mac,
				interface => $neighbor->{dev},
				state     => $state,
				permanent => ( defined($state) && $state eq 'permanent' ) ? 1 : 0,
				# ip marks a router with a "router" key whose value is null.
				router => exists( $neighbor->{router} ) ? 1 : 0,
			}
		);
	} ## end foreach my $neighbor ( @{$neighbors} )

	return \@entries;
} ## end sub parse_ip_neigh_json

1;
