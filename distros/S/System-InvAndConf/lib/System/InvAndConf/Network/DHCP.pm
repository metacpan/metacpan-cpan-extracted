package System::InvAndConf::Network::DHCP;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Network::DHCP - which DHCP server handed out each address, from the client's lease files

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::DHCP;

    my $servers = System::InvAndConf::Network::DHCP::servers( '/var/lib/dhcp/dhclient.eth0.leases' );
    # { '192.0.2.20' => '192.0.2.1' }

=head1 DESCRIPTION

Reads the lease files DHCP clients leave behind, for
C<dhcp_server> of the addresses of L<System::InvAndConf::Network>. Two
formats are understood...

- dhclient :: ISC dhclient's C<lease { ... }> blocks, as used by it on
Linux and FreeBSD, and by NetworkManager's dhclient plugin.

- networkd :: systemd-networkd's C<KEY=value> files, also used by
NetworkManager's internal client.

dhcpcd keeps binary leases, so is not read.

=cut

=head1 FUNCTIONS

=head2 servers

Returns a hash ref of the leased addresses to the server that leased
them, from the given lease files, the format of each worked out from
what is in it. Files that can not be read are skipped. Where an address
is in more than one lease, the one in the newest file, and last in it,
wins.

    my $servers = servers(@files);
    # { '192.0.2.20' => '192.0.2.1' }

=cut

sub servers {
	my (@files) = @_;

	my %servers;
	my @by_age = map { $_->[0] } sort { $a->[1] <=> $b->[1] } map { [ $_, ( stat($_) )[9] // 0 ] } @files;
	foreach my $file (@by_age) {
		my $text = System::InvAndConf::Util::read_text($file);
		next if !defined($text);
		my @leases
			= $text =~ /^\s*lease\s*\{/m
			? @{ parse_dhclient_leases($text) }
			: ( parse_networkd_lease($text) // () );
		foreach my $lease (@leases) {
			$servers{ $lease->{address} } = $lease->{server} if defined( $lease->{server} );
		}
	} ## end foreach my $file (@by_age)

	return \%servers;
} ## end sub servers

=head2 parse_dhclient_leases

Parses a dhclient lease file into an array ref of hash refs, in the
order they are in it, each with C<interface>, C<address> from
C<fixed-address>, and C<server> from
C<option dhcp-server-identifier>, either undef if not there. Leases
without an address are left out.

    my $leases = parse_dhclient_leases($text);
    # [ { interface => 'eth0', address => '192.0.2.20', server => '192.0.2.1' } ]

=cut

sub parse_dhclient_leases {
	my ($text) = @_;

	my @leases;
	foreach my $block ( ( $text // '' ) =~ /^\s*lease\s*\{(.*?)^\s*\}/msg ) {
		my %lease = ( interface => undef, address => undef, server => undef );
		$lease{interface} = $1 if $block =~ /^\s*interface\s+"([^"]+)"\s*;/m;
		$lease{address}   = $1 if $block =~ /^\s*fixed-address\s+([0-9.]+)\s*;/m;
		$lease{server}    = $1 if $block =~ /^\s*option\s+dhcp-server-identifier\s+([0-9.]+)\s*;/m;
		push( @leases, \%lease ) if defined( $lease{address} );
	}

	return \@leases;
} ## end sub parse_dhclient_leases

=head2 parse_networkd_lease

Parses a systemd-networkd style lease file into a hash ref with
C<address> from C<ADDRESS> and C<server> from C<SERVER_ADDRESS>, the
latter undef if not there, or returns undef if it has no address.

    my $lease = parse_networkd_lease("ADDRESS=192.0.2.20\nSERVER_ADDRESS=192.0.2.1\n");
    # { address => '192.0.2.20', server => '192.0.2.1' }

=cut

sub parse_networkd_lease {
	my ($text) = @_;

	my %lease = ( address => undef, server => undef );
	$lease{address} = $1 if ( $text // '' ) =~ /^ADDRESS=([0-9.]+)\s*$/m;
	$lease{server}  = $1 if ( $text // '' ) =~ /^SERVER_ADDRESS=([0-9.]+)\s*$/m;
	return undef if !defined( $lease{address} );

	return \%lease;
} ## end sub parse_networkd_lease

1;
