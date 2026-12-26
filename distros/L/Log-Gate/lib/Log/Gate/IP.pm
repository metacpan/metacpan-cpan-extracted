package Log::Gate::IP;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util        qw( is_plain_arrayref is_plain_hashref );
use Exporter         qw( import );
use Net::Patricia    ();
use Socket           qw( AF_INET AF_INET6 inet_pton inet_ntop );
use Log::Gate::Shape qw( is_non_negative_int );

our @EXPORT_OK = qw( compile_networks ip_in_networks ip_family ip_unmapped ip_network );

=head1 NAME

Log::Gate::IP - What a address is, the network it is in, and if it is in any of a list of them.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Gate::IP qw( compile_networks ip_in_networks ip_network );

    my $networks = compile_networks( [ '192.0.2.0/24', '2001:db8::/32' ], 'my networks' );
    if ( ip_in_networks( $networks, '::ffff:192.0.2.7' ) ) { ... }

    my $network = ip_network( '198.51.100.7', 24 );    # 198.51.100.0/24

=head1 DESCRIPTION

A daemon listening on a dual stack socket writes its IPv4 clients in the IPv4
mapped form of IPv6, C<::ffff:192.0.2.7>. Everything here takes one of those
as the IPv4 address it really is.

Everything here is a plain function holding no state.

=head1 FUNCTIONS

=cut

# the first twelve bytes of a IPv4 mapped IPv6 address, the ::ffff: form.
# built once here rather than per call... every address test builds it to
# decide whether a v6 address is really v4, and it never changes
my $v4_mapped_prefix = ( "\0" x 10 ) . "\xff\xff";

=head2 compile_networks

Compiles a list of networks, a array ref of IPv4/IPv6 addresses and CIDRs,
into the form L</ip_in_networks> takes. Will die on anything unusable, with
the passed $where, C<networks> with out one, leading the error message.

A IPv4 mapped IPv6 entry, the ::ffff: form, at a prefix of 96 or more, or with
none, is compiled as the IPv4 network it names, so C<::ffff:192.0.2.0/120>
holds C<192.0.2.0/24> whichever way an address in it is written. A shorter
prefix reaches past the mapped block into IPv6 proper and stays a IPv6 network.

    my $compiled = compile_networks( $list, $where );

Comes back as a hash holding a L<Net::Patricia> trie per address family the
list has entries for, under C<v4> and C<v6>. A lookup costs about the same
however long the list is, so a whole threat feed of tens of thousands of
entries is fine to check every line against. A empty list compiles to a empty
hash, which holds nothing.

=cut

sub compile_networks {
	my ( $list, $where ) = @_;

	$where //= 'networks';
	if ( !is_plain_arrayref($list) ) {
		die( $where . ' is not a array' );
	}

	my %compiled;
	foreach my $entry ( @{$list} ) {
		if ( !defined($entry) || ref($entry) ne '' || $entry eq '' ) {
			die( $where . ' contains a empty or non-string entry' );
		}

		my ( $addr, $prefix ) = split( /\//, $entry, 2 );

		my $packed = inet_pton( AF_INET, $addr );
		my $bits   = 32;
		if ( !defined($packed) ) {
			$packed = inet_pton( AF_INET6, $addr );
			$bits   = 128;
		}
		if ( !defined($packed) ) {
			die( $where . ' entry "' . $entry . '" is not a IPv4 or IPv6 address or CIDR' );
		}

		$prefix //= $bits;
		if ( !is_non_negative_int($prefix) || $prefix > $bits ) {
			die( $where . ' entry "' . $entry . '" has a invalid prefix length' );
		}

		# a IPv4 mapped IPv6 network, the ::ffff: form, is really a IPv4 one,
		# and ip_in_networks matches a mapped address as its IPv4 self... so one at
		# a prefix of 96 or more becomes the IPv4 network it names, the prefix
		# less the mapped block's 96 bits. a shorter prefix reaches past the
		# mapped block into IPv6 proper, so it stays a IPv6 network
		if ( $bits == 128 && $prefix >= 96 && substr( $packed, 0, 12 ) eq $v4_mapped_prefix ) {
			$packed = substr( $packed, 12 );
			$bits   = 32;
			$prefix = $prefix - 96;
		}

		# a trie per family, made on its first entry... the trie masks the
		# host bits off itself, so 192.0.2.7/24 holds all of 192.0.2.0/24
		my $af     = $bits == 32 ? AF_INET : AF_INET6;
		my $family = $bits == 32 ? 'v4'    : 'v6';
		$compiled{$family} //= Net::Patricia->new($af);
		$compiled{$family}->add_string( inet_ntop( $af, $packed ) . '/' . $prefix, 1 );
	} ## end foreach my $entry ( @{$list} )

	return \%compiled;
} ## end sub compile_networks

=head2 ip_in_networks

Returns 1 when a IP is in any of the networks of a compiled list, else 0.
IPv4 mapped IPv6, the ::ffff: form, is checked as its IPv4 self. Anything
that is not a IP, such as a hostname, is in none.

    if ( ip_in_networks( $compiled, $ip ) ) { ... }

=cut

sub ip_in_networks {
	my ( $compiled, $ip ) = @_;

	if ( !is_plain_hashref($compiled) ) {
		return 0;
	}

	my ( $packed, $bits ) = _pack_ip($ip);
	if ( !defined($packed) ) {
		return 0;
	}

	my $af   = $bits == 32 ? AF_INET : AF_INET6;
	my $trie = $compiled->{ $bits == 32 ? 'v4' : 'v6' };
	if ( !defined($trie) ) {
		return 0;
	}

	# the trie is only ever handed the canonical form of a address already
	# known to be one, never the raw value... its IPv4 lookup goes through
	# inet_aton, which would look a hostname up, and it dies on anything it
	# can not parse
	return defined( $trie->match_string( inet_ntop( $af, $packed ) ) ) ? 1 : 0;
} ## end sub ip_in_networks

=head2 ip_family

Returns C<v4> or C<v6> for a IP, or undef for anything that is not one. A IPv4
mapped IPv6, the ::ffff: form, counts as C<v4>, since that is what it really
is. Lets a caller pick the family's own subnet prefix before
handing it to L</ip_network>, so a v4 prefix is never applied to a v6 address.

    my $family = ip_family($ip);   # 'v4', 'v6', or undef

=cut

sub ip_family {
	my ($ip) = @_;

	my ( undef, $bits ) = _pack_ip($ip);
	if ( !defined($bits) ) {
		return undef;
	}
	return $bits == 32 ? 'v4' : 'v6';
}

=head2 ip_unmapped

Returns a IPv4 mapped IPv6 address, the ::ffff: form however it is spelled, as
the IPv4 address it really is. Anything else, a value that is no IP included,
is returned as it is. For what is looked up or compared by address, a dual
stack daemon writing its IPv4 clients that way.

    my $address = ip_unmapped('::ffff:192.0.2.7');    # '192.0.2.7'
    my $address = ip_unmapped('2001:db8::1');         # '2001:db8::1'

=cut

sub ip_unmapped {
	my ($ip) = @_;

	my ( $packed, $bits ) = _pack_ip($ip);
	if ( !defined($packed) || $bits != 32 ) {
		return $ip;
	}

	return inet_ntop( AF_INET, $packed );
} ## end sub ip_unmapped

=head2 ip_network

Returns the canonical network address of a IP at the given prefix length, as a
C<address/prefix> CIDR string, or undef when the value is not a IP. The host
bits below the prefix are masked off, so C<ip_network('65.49.1.118', 24)>
returns C<65.49.1.0/24>. A IPv4 mapped IPv6 address, the ::ffff: form, is treated as its
IPv4 self, so the caller passes the family's own prefix (1..32 for IPv4,
1..128 for IPv6). undef prefix, or one out of range for the family, returns
undef.

    my $net = ip_network( $ip, 24 );   # '65.49.1.0/24' or undef

=cut

sub ip_network {
	my ( $ip, $prefix ) = @_;

	# a IPv4 mapped IPv6 is really IPv4, so it nets under the v4 prefix
	my ( $packed, $bits ) = _pack_ip($ip);
	if ( !defined($packed) || !is_non_negative_int($prefix) || $prefix < 1 || $prefix > $bits ) {
		return undef;
	}

	# mask the host bits off, whole bytes then the partial byte
	my ( $whole_bytes, $mask ) = _prefix_split($prefix);
	my $masked = substr( $packed, 0, $whole_bytes );
	if ( defined($mask) ) {
		$masked .= ( substr( $packed, $whole_bytes, 1 ) &. $mask );
	}
	$masked .= "\0" x ( length($packed) - length($masked) );

	my $network = inet_ntop( $bits == 32 ? AF_INET : AF_INET6, $masked );
	if ( !defined($network) ) {
		return undef;
	}

	return $network . '/' . $prefix;
} ## end sub ip_network

# packs a IP for comparing by value... a IPv4 as itself, a IPv6 as itself, and
# a IPv4 mapped IPv6, the ::ffff: form, as the IPv4 it really is, so it is
# matched and netted as one.
#
# args:
#   $ip :: the address string, such as "192.0.2.7", "2001:db8::1", or
#          "::ffff:192.0.2.7"
#
# returns:
#   the two item list ( $packed, $bits )... $packed the 4 or 16 byte
#   network-order address, $bits 32 or 128 to match. the empty list for
#   anything that is not a IP, a ref or undef included
#
# example:
#   my ( $packed, $bits ) = _pack_ip('::ffff:192.0.2.7');    # 192.0.2.7's 4 bytes, 32
#   my ( $packed, $bits ) = _pack_ip('2001:db8::1');         # 16 bytes, 128
sub _pack_ip {
	my ($ip) = @_;

	if ( !defined($ip) || ref($ip) ne '' ) {
		return ();
	}

	my $packed = inet_pton( AF_INET, $ip );
	if ( defined($packed) ) {
		return ( $packed, 32 );
	}

	my $packed6 = inet_pton( AF_INET6, $ip );
	if ( !defined($packed6) ) {
		return ();
	}
	if ( substr( $packed6, 0, 12 ) eq $v4_mapped_prefix ) {
		return ( substr( $packed6, 12 ), 32 );
	}
	return ( $packed6, 128 );
} ## end sub _pack_ip

# splits a prefix length into the whole bytes it covers and the mask of the
# partial byte after them, the split ip_network masks a address under.
#
# args:
#   $prefix :: the prefix length in bits, a int already known to suit its
#              family, 0..32 for IPv4 or 0..128 for IPv6
#
# returns:
#   the two item list ( $whole_bytes, $mask )... $whole_bytes the count of
#   bytes kept whole, $mask a one byte string masking the byte after them,
#   or undef when the prefix ends on a byte boundary
#
# example:
#   my ( $whole_bytes, $mask ) = _prefix_split(20);    # 2, "\xf0"
#   my ( $whole_bytes, $mask ) = _prefix_split(24);    # 3, undef
sub _prefix_split {
	my ($prefix) = @_;

	my $whole_bytes = int( $prefix / 8 );
	my $spare_bits  = $prefix % 8;
	if ( !$spare_bits ) {
		return ( $whole_bytes, undef );
	}
	return ( $whole_bytes, chr( 0xFF << ( 8 - $spare_bits ) & 0xFF ) );
} ## end sub _prefix_split

1;
