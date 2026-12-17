package System::InvAndConf::Network::Inventory::ARP;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Socket  qw(AF_INET AF_INET6 inet_pton);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Network::Inventory::ARP - the ARP and NDP tables, the IPv4 and IPv6 neighbor caches

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::ARP;

    my $arp = System::InvAndConf::Network::Inventory::ARP->collect;
    foreach my $entry ( @{$arp} ) {
        print $entry->{interface}, ' ', $entry->{address}, ' ', ( $entry->{mac} // '-' ), "\n";
    }

=head1 DESCRIPTION

Collects an array ref of the entries in the kernel's neighbor caches, ARP
for IPv4 and NDP for IPv6, as hash refs, sorted by interface, family,
and address.

Dynamic entries come and go as hosts are talked to, so the list changes
from one run to the next. C<permanent> picks out the static ones.

- family :: C<inet> or C<inet6>.

- address :: The neighbor's IP address, without a C<%> zone, as the
interface is its own field.

- mac :: The link layer address, lower cased, or undef if not known yet,
as for an incomplete or failed entry.

- interface :: The interface it is on.

- state :: The OS's own name for its state, lower cased. On Linux, the
NUD state, such as C<reachable>, C<stale>, C<delay>, C<probe>,
C<failed>, C<incomplete>, C<permanent>, or C<noarp>. On FreeBSD for
IPv6, the ndp state, C<reachable>, C<stale>, C<delay>, C<probe>,
C<incomplete>, C<nostate>, or C<waitdelete>. On FreeBSD for IPv4, arp
gives no state, so it is C<permanent>, C<incomplete>, or C<expired>
when arp says so, else undef.

- permanent :: 1 if it never expires, as for one added statically, else
0. FreeBSD also lists the host's own addresses as permanent.

- router :: 1 if the neighbor says it is a router, else 0. Only NDP
knows this, so it is always 0 for IPv4.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Network::Inventory::ARP::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Network::Inventory::ARP::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>. Takes no options of its own.

=head2 sort_entries

Sorts entries by interface, then family, C<inet> first, then address in
numeric order, so C<192.0.2.9> comes before C<192.0.2.10>. Used by the
backends.

- entries :: Array ref of entry hash refs, as described above.

Returns a new array ref.

    my $sorted = System::InvAndConf::Network::Inventory::ARP->sort_entries(
        [
            { family => 'inet', address => '192.0.2.10', interface => 'em0' },
            { family => 'inet', address => '192.0.2.9',  interface => 'em0' },
        ]
    );
    # [ { ... address => '192.0.2.9' ... }, { ... address => '192.0.2.10' ... } ]

=cut

sub sort_entries {
	my ( $class, $entries ) = @_;

	# Pack each address once, so sort compares bytes. One that does not
	# pack, which should not happen, sorts by its text after the rest.
	my %packed_address;
	foreach my $entry ( @{$entries} ) {
		my $socket_family = $entry->{family} eq 'inet6' ? AF_INET6 : AF_INET;
		$packed_address{ $entry->{address} } = inet_pton( $socket_family, $entry->{address} )
			// "\xff" . $entry->{address};
	}

	my @sorted_entries = sort {
			   $a->{interface} cmp $b->{interface}
			|| $a->{family} cmp $b->{family}
			|| $packed_address{ $a->{address} } cmp $packed_address{ $b->{address} }
	} @{$entries};

	return \@sorted_entries;
} ## end sub sort_entries

1;
