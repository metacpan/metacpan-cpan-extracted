package System::InvAndConf::Network::Inventory::ARP::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::ARP;

=head1 NAME

System::InvAndConf::Network::Inventory::ARP::backends::FreeBSD - the FreeBSD ARP and NDP tables

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# ndp's one letter states to their names.
our %NDP_STATES = (
	N => 'nostate',
	W => 'waitdelete',
	I => 'incomplete',
	R => 'reachable',
	S => 'stale',
	D => 'delay',
	P => 'probe',
);

=head1 DESCRIPTION

Uses C<arp --libxo json -an> for IPv4 and C<ndp --libxo json -an> for
IPv6. Both list the host's own addresses too, as permanent entries.

=head1 METHODS

=head2 collect

Returns an array ref of entries, see
L<System::InvAndConf::Network::Inventory::ARP>. Dies if arp or ndp fails
or is missing, or their output is not what is expected.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $arp = System::InvAndConf::Util::libxo_json( 'arp', '-an' );
	die( 'arp -an failed' . "\n" ) if !defined($arp);
	my $ndp = System::InvAndConf::Util::libxo_json( 'ndp', '-an' );
	die( 'ndp -an failed' . "\n" ) if !defined($ndp);

	my @entries = ( @{ parse_arp($arp) }, @{ parse_ndp($ndp) } );

	return System::InvAndConf::Network::Inventory::ARP->sort_entries( \@entries );
} ## end sub collect

=head2 parse_arp

Parses the decoded C<arp --libxo json -an> output into IPv4 entries,
unsorted. Dies if it has no C<arp-cache> list.

    my $entries = parse_arp(
        {
            arp => {
                'arp-cache' => [
                    {
                        'ip-address'  => '192.0.2.1',
                        'mac-address' => '00:00:5e:00:53:01',
                        interface     => 'em0',
                        expires       => 1199,
                        type          => 'ethernet'
                    }
                ]
            }
        }
    );
    # [ { family => 'inet', address => '192.0.2.1', mac => '00:00:5e:00:53:01', interface => 'em0',
    #     state => undef, permanent => 0, router => 0 } ]

=cut

sub parse_arp {
	my ($data) = @_;

	my $cache;
	if ( ref($data) eq 'HASH' && ref( $data->{arp} ) eq 'HASH' ) {
		$cache = $data->{arp}{'arp-cache'};
	}
	die( 'arp -an did not return an arp-cache list' . "\n" ) if ref($cache) ne 'ARRAY';

	my @entries;
	foreach my $neighbor ( @{$cache} ) {
		next if ref($neighbor) ne 'HASH';
		next if !defined( $neighbor->{'ip-address'} ) || !defined( $neighbor->{interface} );

		# arp only says when an entry is permanent, incomplete, or expired.
		my $mac;
		my $state;
		if ( defined( $neighbor->{'mac-address'} ) ) {
			$mac = lc( $neighbor->{'mac-address'} );
		} else {
			$state = 'incomplete';
		}
		my $permanent = _is_set( $neighbor->{permanent} );
		if ($permanent) {
			$state = 'permanent';
		} elsif ( _is_set( $neighbor->{expired} ) ) {
			$state = 'expired';
		}

		push(
			@entries,
			{
				family    => 'inet',
				address   => $neighbor->{'ip-address'},
				mac       => $mac,
				interface => $neighbor->{interface},
				state     => $state,
				permanent => $permanent,
				router    => 0,
			}
		);
	} ## end foreach my $neighbor ( @{$cache} )

	return \@entries;
} ## end sub parse_arp

# _is_set
#
# Checks a flag arp's or ndp's libxo output sets, such as permanent, which may be
# a JSON true or the string "true", and is left out when not set.
#
# Args...
#   - value :: The value of the key, or undef if it is not there.
#
# Returns 1 if it is set, else 0.
#
# Example...
#   _is_set('true');    # 1
#   _is_set(undef);     # 0
sub _is_set {
	my ($value) = @_;

	return 0 if !defined($value);
	return 0 if $value eq 'false' || $value eq '0' || $value eq '';

	return 1;
}

=head2 parse_ndp

Parses the decoded C<ndp --libxo json -an> output into IPv6 entries,
unsorted. Each has the C<address>, C<mac-address> or C<(incomplete)>,
C<interface>, C<permanent> if so, the one letter C<neighbor-state>, and
C<nd-flags>, C<R> in which means a router. The C<%> zone of a link local
address is dropped. Dies if it has no C<neighbor-cache> list.

    my $entries = parse_ndp(
        {
            ndp => {
                'neighbor-cache' => [
                    {
                        address          => 'fe80::1%em0',
                        'mac-address'    => '00:00:5e:00:53:01',
                        interface        => 'em0',
                        expires_sec      => 86398,
                        'neighbor-state' => 'S',
                        'nd-flags'       => 'R'
                    }
                ]
            }
        }
    );
    # [ { family => 'inet6', address => 'fe80::1', mac => '00:00:5e:00:53:01', interface => 'em0',
    #     state => 'stale', permanent => 0, router => 1 } ]

=cut

sub parse_ndp {
	my ($data) = @_;

	my $cache;
	if ( ref($data) eq 'HASH' && ref( $data->{ndp} ) eq 'HASH' ) {
		$cache = $data->{ndp}{'neighbor-cache'};
	}
	die( 'ndp -an did not return a neighbor-cache list' . "\n" ) if ref($cache) ne 'ARRAY';

	my @entries;
	foreach my $neighbor ( @{$cache} ) {
		next if ref($neighbor) ne 'HASH';
		my $address = lc( $neighbor->{address} // '' );
		next if $address !~ /:/ || !defined( $neighbor->{interface} );
		$address =~ s/%.*\z//;

		my $mac = $neighbor->{'mac-address'};
		$mac = defined($mac) && $mac ne '(incomplete)' ? lc($mac) : undef;

		push(
			@entries,
			{
				family    => 'inet6',
				address   => $address,
				mac       => $mac,
				interface => $neighbor->{interface},
				state     => $NDP_STATES{ $neighbor->{'neighbor-state'} // '' },
				permanent => _is_set( $neighbor->{permanent} ),
				router    => ( $neighbor->{'nd-flags'} // '' ) =~ /R/ ? 1 : 0,
			}
		);
	} ## end foreach my $neighbor ( @{$cache} )

	return \@entries;
} ## end sub parse_ndp

1;
