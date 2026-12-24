#!/usr/bin/perl

# nth() with a bitstep, and inaddr(), on IPv6 blocks.

use strict;
use warnings;

use Test2::V0;
use Net::Netmask;

sub block { return Net::Netmask->new2( $_[0] ) }

# nth() with a bitstep: the step must be exact, not a rounded float
my @nth = (
    # block, index, bitstep, expected
    [ '2001:db8::/32', 0,     64,  '2001:db8::' ],
    [ '2001:db8::/32', 1,     64,  '2001:db8:0:1::' ],
    [ '2001:db8::/32', 3,     48,  '2001:db8:3::' ],
    [ '2001:db8::/32', 65535, 48,  '2001:db8:ffff::' ],
    [ '2001:db8::/32', 65536, 48,  undef ],
    [ '2001:db8::/32', -1,    64,  '2001:db8:ffff:ffff::' ],
    [ '2001:db8::/32', -1,    48,  '2001:db8:ffff::' ],
    [ '2001:db8::/32', 1,     128, '2001:db8::1' ],
    [ '::/0',          1,     1,   '8000::' ],
    [ '::/0',          -1,    3,   'e000::' ],
);
for my $test (@nth) {
    my ( $net, $index, $bitstep, $expected ) = @$test;
    is( scalar block($net)->nth( $index, $bitstep ),
        $expected, "$net nth($index, $bitstep)" );
}

my $parent  = block('2001:db8::/60');
my @subnets = $parent->enumerate(64);
is( scalar(@subnets), 16, '/60 contains 16 /64s' );
is( [ map { $parent->nth( $_, 64 ) } 0 .. 15 ], \@subnets, 'nth agrees with enumerate' );

# inaddr() must keep leading zeros
my @inaddr = (
    [ '64:ff9b::/96', ( '0.' x 16 ) . 'b.9.f.f.4.6.0.0.ip6.arpa' ],
    [ '1:2::/32',      '2.0.0.0.1.0.0.0.ip6.arpa' ],
    [ '::1/128',       '1.' . ( '0.' x 31 ) . 'ip6.arpa' ],
    [ '::/8',          '0.0.ip6.arpa' ],
    [ '2001:db8::/32', '8.b.d.0.1.0.0.2.ip6.arpa' ],
    [ '::/0',          'ip6.arpa' ],
    [ '64:ff9b::/33',  map { "$_.b.9.f.f.4.6.0.0.ip6.arpa" } 0 .. 7 ],
    [ '8000::/1',      map { "$_.ip6.arpa" } 8, 9, 'a' .. 'f' ],
    [ '2000::/3',      '2.ip6.arpa', '3.ip6.arpa' ],
);
for my $test (@inaddr) {
    my ( $net, @expected ) = @$test;
    my @got;
    ok( no_warnings { @got = block($net)->inaddr }, "$net inaddr does not warn" );
    is( \@got, \@expected, "$net inaddr" );
}

done_testing;
