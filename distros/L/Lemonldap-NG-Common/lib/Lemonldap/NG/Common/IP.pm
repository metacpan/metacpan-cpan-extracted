package Lemonldap::NG::Common::IP;

use strict;
use base 'Exporter';
use Net::CIDR;
use Socket qw(AF_INET6 inet_ntop inet_pton);

our $VERSION   = '2.24.0';
our @EXPORT_OK = qw(isPublicIP isSpecialIP);

# Special-purpose ranges: every range of the IANA IPv4 and IPv6
# special-purpose address registries ("this network", private, shared,
# loopback, link-local, IETF protocol assignments, documentation, 6to4 relay,
# AS112, AMT, benchmark, multicast and reserved), including the few globally
# reachable ones (AS112, AMT), plus the IPv6 ranges that embed an IPv4
# address
our @specialIPv4 = qw(
  0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16
  172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.31.196.0/24 192.52.193.0/24
  192.88.99.0/24 192.168.0.0/16 192.175.48.0/24 198.18.0.0/15
  198.51.100.0/24 203.0.113.0/24 224.0.0.0/3
);
our @specialIPv6 = qw(
  ::/96 ::ffff:0:0/96 64:ff9b::/96 64:ff9b:1::/48 100::/64 100:0:0:1::/64
  2001::/23 2001:db8::/32 2002::/16 2620:4f:8000::/48 3fff::/20 5f00::/16
  fc00::/7 fe80::/10 fec0::/10 ff00::/8
);

## @function boolean isSpecialIP($ip)
# Tell if $ip is in a special-purpose range
# @param $ip IPv4 (dotted decimal) or IPv6 address, with an optional IPv6
# zone index
# @return 1 if special, 0 if not, undef if $ip is not a valid address
sub isSpecialIP {
    my ($ip) = @_;
    return undef unless defined $ip;
    $ip =~ s/%.*$//;    # IPv6 zone index
    my @nets = @specialIPv4;
    if ( $ip =~ /:/ ) {
        my $packed = inet_pton( AF_INET6, $ip );
        return undef unless defined $packed;
        $ip   = inet_ntop( AF_INET6, $packed );
        @nets = @specialIPv6;
    }
    else {
        return undef
          unless $ip =~ /^\d{1,3}(?:\.\d{1,3}){3}\z/a
          and !grep { $_ > 255 } split /\./, $ip;
    }
    my $res = eval { Net::CIDR::cidrlookup( $ip, @nets ) };
    return undef if $@ or !defined $res;
    return $res ? 1 : 0;
}

## @function boolean isPublicIP($ip)
# Tell if $ip is outside the special-purpose ranges. Fails closed: an address
# that cannot be checked is not public
# @param $ip IPv4 (dotted decimal) or IPv6 address
# @return 1 if public, 0 otherwise
sub isPublicIP {
    my $special = isSpecialIP(@_);
    return ( defined $special and !$special ) ? 1 : 0;
}

1;
