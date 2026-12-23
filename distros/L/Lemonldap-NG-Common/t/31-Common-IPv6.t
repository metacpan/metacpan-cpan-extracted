use strict;
use warnings;
use Test::More;
use Socket qw(AF_INET6 inet_pton);

use_ok('Lemonldap::NG::Common::IPv6');

# expand6(): 8 groups of 4 lowercase hex digits, IPv4 tails included
my @expand = (
    [ '::1',              '0000:0000:0000:0000:0000:0000:0000:0001' ],
    [ '1:2:3:4:5:6:7:8',  '0001:0002:0003:0004:0005:0006:0007:0008' ],
    [ '::2.0.2.1',        '0000:0000:0000:0000:0000:0000:0200:0201' ],
    [ '::ffff:192.0.2.1', '0000:0000:0000:0000:0000:ffff:c000:0201' ],
);
foreach my $case (@expand) {
    is( Lemonldap::NG::Common::IPv6::expand6( $case->[0] ),
        $case->[1], "expand6('$case->[0]')" );
}

# Invalid input must not be reported as a valid address
ok( !defined Lemonldap::NG::Common::IPv6::expand6('garbage'),
    'expand6() rejects garbage' );
ok( !defined Lemonldap::NG::Common::IPv6::expand6('1:2:3'),
    'expand6() rejects an incomplete address' );

# compact6() must always return a valid representation of the same address
for my $a ( '0:1::', '::4:0:b:a:d', '1:0:0:2:0:0:0:3', '::', '::1', '1::' ) {
    my $expanded = Lemonldap::NG::Common::IPv6::expand6($a);
    my $compact  = Lemonldap::NG::Common::IPv6::compact6($expanded);
    ok(
        defined inet_pton( AF_INET6, $compact ),
        "compact6 of $a is valid ($compact)"
    );
    is(
        inet_pton( AF_INET6, $compact ),
        inet_pton( AF_INET6, $a ),
        "compact6 of $a is the same address"
    );
}
is(
    Lemonldap::NG::Common::IPv6::compact6(
        Lemonldap::NG::Common::IPv6::expand6('1:0:0:2:0:0:0:3')
    ),
    '1:0:0:2::3',
    'longest run compressed'
);

# net6() works on IPv4-mapped addresses and validates the prefix length
is(
    Lemonldap::NG::Common::IPv6::net6( '::ffff:192.0.2.1', 128 ),
    Lemonldap::NG::Common::IPv6::net6( '::ffff:c000:201',  128 ),
    'net6 of an IPv4-mapped address'
);
ok(
    !defined Lemonldap::NG::Common::IPv6::net6( '::1', 129 ),
    'net6() rejects a prefix length greater than 128'
);
ok( !defined Lemonldap::NG::Common::IPv6::net6( 'garbage', 64 ),
    'net6() rejects an invalid address' );

done_testing();
