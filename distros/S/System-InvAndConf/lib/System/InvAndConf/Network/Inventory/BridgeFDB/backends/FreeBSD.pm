package System::InvAndConf::Network::Inventory::BridgeFDB::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::BridgeFDB;

=head1 NAME

System::InvAndConf::Network::Inventory::BridgeFDB::backends::FreeBSD - FreeBSD bridge forwarding tables

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Lists the bridges with C<ifconfig -g bridge>, then reads each one's
table with C<ifconfig BRIDGE addr>. An entry with C<STATIC> in its flags
is C<permanent>. VLAN 0 means none.

=head1 METHODS

=head2 collect

Returns an array ref of entries, unsorted, see
L<System::InvAndConf::Network::Inventory::BridgeFDB>. Dies if ifconfig
fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $group = System::InvAndConf::Util::run_command( 'ifconfig', '-g', 'bridge' );
	die( 'ifconfig -g bridge failed' . "\n" ) if !defined($group);

	my @entries;
	foreach my $bridge ( grep { /\A[A-Za-z0-9_.\-]+\z/ } split( /\s+/, $group ) ) {
		my $output = System::InvAndConf::Util::run_command( 'ifconfig', $bridge, 'addr' );
		die( 'ifconfig ' . $bridge . ' addr failed' . "\n" ) if !defined($output);
		push( @entries, @{ parse_ifconfig_addr( $bridge, $output ) } );
	}

	return \@entries;
} ## end sub collect

=head2 parse_ifconfig_addr

Parses C<ifconfig BRIDGE addr> output into entries, unsorted. Each line
is the MAC, C<VlanN>, the member port, the seconds until it expires, and
the flags, such as C<flags=0E<lt>E<gt>> or C<flags=1E<lt>STATICE<gt>>.

    my $entries = parse_ifconfig_addr( 'bridge0', "00:00:5e:00:53:01 Vlan0 tap0 1159 flags=0<>\n" );
    # [ { bridge => 'bridge0', port => 'tap0', mac => '00:00:5e:00:53:01', vlan_id => undef, permanent => 0 } ]

=cut

sub parse_ifconfig_addr {
	my ( $bridge, $output ) = @_;

	my @entries;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A\s*([0-9a-fA-F:]{11,17})\s+Vlan([0-9]+)\s+(\S+)\s+[0-9]+\s+flags=[0-9a-fA-F]+<([^>]*)>/;
		my $mac   = lc($1);
		my $vlan  = $2;
		my $port  = $3;
		my $flags = $4;
		next if System::InvAndConf::Network::Inventory::BridgeFDB->is_multicast($mac);

		push(
			@entries,
			{
				bridge    => $bridge,
				port      => $port,
				mac       => $mac,
				vlan_id   => $vlan                                            ? $vlan + 0 : undef,
				permanent => ( grep { $_ eq 'STATIC' } split( /,/, $flags ) ) ? 1         : 0,
			}
		);
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@entries;
} ## end sub parse_ifconfig_addr

1;
