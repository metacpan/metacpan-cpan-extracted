package System::InvAndConf::Network::Inventory::BridgeFDB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Network::Inventory::BridgeFDB - the forwarding tables of bridges, which port each MAC is behind

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::BridgeFDB;

    my $fdb = System::InvAndConf::Network::Inventory::BridgeFDB->collect;
    foreach my $entry ( @{$fdb} ) {
        print $entry->{bridge}, ' ', $entry->{port}, ' ', $entry->{mac}, "\n";
    }

    # leaving out Docker's bridges, whose containers come and go
    my $some = System::InvAndConf::Network::Inventory::BridgeFDB->collect( skip => [ 'docker*', 'br-*' ] );

=head1 DESCRIPTION

Collects an array ref of the MACs each bridge has learned or been given,
and the member port each is behind, as hash refs, sorted by bridge,
port, VLAN, and MAC. On a host with VMs or containers, the port of a
guest's MAC is its tap, vnet, veth, or epair, and a MAC behind a
physical port is out on the network beyond it.

Learned entries age out after a few minutes of silence, 300 seconds by
default on Linux and 1200 on FreeBSD, so the list changes from one run
to the next. C<permanent> picks out the static ones.

Left out are the bridge's own MACs and those of its ports, multicast
MACs, and on Linux the entries a NIC has for itself outside any bridge.

- bridge :: The bridge, such as C<virbr0> or C<bridge0>.

- port :: The member interface the MAC is behind.

- mac :: The MAC, lower cased.

- vlan_id :: The VLAN it is on, for a bridge that filters VLANs, else
undef.

- permanent :: 1 for an entry added as static, else 0.

=head2 Options

- skip :: Array ref of globs of bridges to leave out, C<*> matching any
run of characters and C<?> one, such as C<docker*>.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Network::Inventory::BridgeFDB::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Network::Inventory::BridgeFDB::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect> and L</Options>. The backend
gives every bridge, and the skipped ones are left out here.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $entries = $class->backend(%opts)->collect(%opts);

	my @skip_patterns;
	foreach my $glob ( @{ $opts{skip} // [] } ) {
		my $pattern = quotemeta($glob);
		$pattern =~ s/\\\*/.*/g;
		$pattern =~ s/\\\?/./g;
		push( @skip_patterns, $pattern );
	}
	if (@skip_patterns) {
		my $skip_regex = join( '|', @skip_patterns );
		$entries = [ grep { $_->{bridge} !~ /\A(?:$skip_regex)\z/ } @{$entries} ];
	}

	return $class->sort_entries($entries);
} ## end sub collect

=head2 is_multicast

Returns 1 if a MAC, as colon separated hex, is multicast or broadcast,
the low bit of its first octet being set, else 0. Used by the backends.

    System::InvAndConf::Network::Inventory::BridgeFDB->is_multicast('33:33:00:00:00:01');    # 1

=cut

sub is_multicast {
	my ( $class, $mac ) = @_;

	return 0 if !defined($mac) || $mac !~ /\A([0-9a-f]{1,2})[:\-]/i;

	return hex($1) & 1 ? 1 : 0;
}

=head2 sort_entries

Sorts entries by bridge, port, VLAN, an undef VLAN first, and MAC.
Returns a new array ref.

    my $sorted = System::InvAndConf::Network::Inventory::BridgeFDB->sort_entries( \@entries );

=cut

sub sort_entries {
	my ( $class, $entries ) = @_;

	my @sorted_entries = sort {
			   $a->{bridge} cmp $b->{bridge}
			|| $a->{port} cmp $b->{port}
			|| ( $a->{vlan_id} // -1 ) <=> ( $b->{vlan_id} // -1 )
			|| $a->{mac} cmp $b->{mac}
	} @{$entries};

	return \@sorted_entries;
} ## end sub sort_entries

1;
