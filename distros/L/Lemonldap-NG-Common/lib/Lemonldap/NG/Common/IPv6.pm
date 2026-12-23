package Lemonldap::NG::Common::IPv6;

use strict;
use base 'Exporter';
use Socket qw(AF_INET6 inet_ntop inet_pton);

our $VERSION = '2.24.0';
our @EXPORT  = qw(&isIPv6 &net6 &expand6);

sub isIPv6 {
    my ($ip) = @_;
    return 0 unless defined $ip;
    return defined inet_pton( AF_INET6, $ip ) ? 1 : 0;
}

sub net6 {
    my ( $ip, $bits ) = @_;

    $bits = 128 unless defined $bits;
    return undef if $bits < 0 or $bits > 128;

    # inet_pton() validates the address and handles IPv4 tails
    # (::ffff:192.0.2.1,...)
    my $packed = inet_pton( AF_INET6, $ip );
    return undef unless defined $packed;

    my $bytes = int( $bits / 8 );
    my $rest  = $bits % 8;

    my $net = substr( $packed, 0, $bytes );
    if ($rest) {
        my $mask = ( 0xff << ( 8 - $rest ) ) & 0xff;
        $net .= chr( ord( substr( $packed, $bytes, 1 ) ) & $mask );
    }
    $net .= "\0" x ( 16 - length($net) );

    return compact6(
        join( ':', map { sprintf '%04x', $_ } unpack( 'n8', $net ) ) );
}

sub expand6 {
    my ($ip) = @_;

    my $packed = inet_pton( AF_INET6, $ip );
    return undef unless defined $packed;

    return join( ':', map { sprintf '%04x', $_ } unpack( 'n8', $packed ) );
}

sub compact6 {
    my ($ip) = @_;

    my $packed = inet_pton( AF_INET6, $ip );
    return undef unless defined $packed;

    # inet_ntop() returns the canonical compressed form (RFC 5952)
    return inet_ntop( AF_INET6, $packed );
}

1;
