package System::InvAndConf::Network::Inventory::BridgeFDB::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::BridgeFDB;

=head1 NAME

System::InvAndConf::Network::Inventory::BridgeFDB::backends::Linux - Linux bridge forwarding tables

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<bridge -j fdb show>, from iproute2, as C<ip> is. Only entries
with a C<master>, a bridge, are kept. Of those, C<permanent> ones are
the MACs of the bridge and its ports, so are left out, C<static> ones
were added by hand and are C<permanent> here, and the rest were learned.

The kernel gives a VLAN even for a bridge that does not filter them, so
it is only kept for one whose C<bridge/vlan_filtering> in sysfs is 1.
On such a bridge, an entry added as static shows up twice, once with a
VLAN and once with none, so an entry without a VLAN is dropped when the
same bridge, port, and MAC has one with a VLAN.

=head1 METHODS

=head2 collect

Returns an array ref of entries, unsorted, see
L<System::InvAndConf::Network::Inventory::BridgeFDB>. Returns an empty
array ref if there is no bridge command and no bridges, as on a host
without iproute2's bridge tool there is nothing to read. Dies if it
fails otherwise.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $json = System::InvAndConf::Util::run_command( 'bridge', '-j', 'fdb', 'show' );
	if ( !defined($json) ) {
		my @bridges = glob( System::InvAndConf::Util::root_path('/sys/class/net/*/bridge') );
		return [] if !@bridges;
		die( 'bridge -j fdb show failed' . "\n" );
	}

	# The flag file is /sys/class/net/BRIDGE/bridge/vlan_filtering.
	my %filtering;
	foreach my $flag_file ( glob( System::InvAndConf::Util::root_path('/sys/class/net/*/bridge/vlan_filtering') ) ) {
		next if ( System::InvAndConf::Util::read_text($flag_file) // '' ) ne '1';
		my $bridge = ( split( /\//, $flag_file ) )[-3];
		$filtering{$bridge} = 1;
	}

	return parse_bridge_fdb_json( $json, \%filtering );
} ## end sub collect

=head2 parse_bridge_fdb_json

Parses C<bridge -j fdb show> output into entries, unsorted, as
described above. Dies if it is not valid JSON or not an array.

- json :: The output.

- filtering :: Hash ref whose keys are the bridges that filter VLANs.

    my $entries = parse_bridge_fdb_json(
        '[{"mac":"00:00:5e:00:53:01","ifname":"vnet0","flags":[],"master":"virbr0","state":""}]', {} );
    # [ { bridge => 'virbr0', port => 'vnet0', mac => '00:00:5e:00:53:01', vlan_id => undef, permanent => 0 } ]

=cut

sub parse_bridge_fdb_json {
	my ( $json, $filtering ) = @_;

	my $fdb = JSON->new->decode($json);
	die( 'bridge -j fdb show did not return an array' . "\n" ) if ref($fdb) ne 'ARRAY';

	my %entries;
	foreach my $record ( @{$fdb} ) {
		next if ref($record) ne 'HASH';
		my $bridge = $record->{master};
		my $port   = $record->{ifname};
		my $mac    = $record->{mac};
		next if !defined($bridge) || !defined($port) || !defined($mac);
		next if $port eq $bridge;
		my $state = $record->{state} // '';
		next if $state eq 'permanent';
		$mac = lc($mac);
		next if System::InvAndConf::Network::Inventory::BridgeFDB->is_multicast($mac);

		my $vlan_id;
		if ( $filtering->{$bridge} && defined( $record->{vlan} ) && $record->{vlan} =~ /\A[0-9]+\z/ ) {
			$vlan_id = $record->{vlan} + 0;
		}
		$entries{ join( '|', $bridge, $port, $mac, $vlan_id // '' ) } = {
			bridge    => $bridge,
			port      => $port,
			mac       => $mac,
			vlan_id   => $vlan_id,
			permanent => $state eq 'static' ? 1 : 0,
		};
	} ## end foreach my $record ( @{$fdb} )

	# Drop the copy without a VLAN of an entry that also has one.
	foreach my $key ( keys(%entries) ) {
		my $entry = $entries{$key};
		next if !defined( $entry->{vlan_id} );
		delete( $entries{ join( '|', $entry->{bridge}, $entry->{port}, $entry->{mac}, '' ) } );
	}

	return [ values(%entries) ];
} ## end sub parse_bridge_fdb_json

1;
