use warnings;
use strict;
use Test::More;

BEGIN {
    use_ok('Lemonldap::NG::Common::Safelib');
}

# [ ip, network, expected ]
my @cases = (
    [ '::',               '1::/111',          0 ],
    [ '2a00:1450::1',     '2001:db8::/32',    0 ],
    [ 'fc00::1',          'fe80::/10',        0 ],
    [ '2001:db8::2',      '2001:db8::1',      0 ],
    [ '',                 '',                 0 ],
    [ 'garbage',          '::/0',             0 ],
    [ '192.168.1.1',      '2001:db8::/32',    0 ],
    [ '::1',              '::1/128',          1 ],
    [ '2001:db8::2',      '2001:db8::/32',    1 ],
    [ '2001:db8:1::1',    '2001:db8::/32',    1 ],
    [ 'fe80::1',          'fe80::/10',        1 ],
    [ '2001:db8::1',      '2001:db8::/33',    1 ],
    [ '2001:db8:8000::1', '2001:db8::/33',    0 ],
    [ '203f::1',          '2000::/10',        1 ],
    [ '20ff::1',          '2000::/10',        0 ],
    [ '2001:db8::1',      '::/0',             1 ],
    [ '2001:db8::1',      '2001:db8::/129',   0 ],
    [ '2001:db8::1',      '2001:db8::/32/64', 0 ],
    [ '2001:db8::1',      '2001:db8::/',      0 ],

    # A bare address is a host route
    [ '2001:db8::1', '2001:db8::1', 1 ],
    [ '192.168.1.1', '192.168.1.1', 1 ],

    # IPv4 is now handled too
    [ '192.168.1.1', '192.168.1.0/24', 1 ],
    [ '192.168.1.1', '192.168.2.0/24', 0 ],

    # IPv4-mapped IPv6 addresses match IPv4 networks (Net::CIDR >= 0.20)
    [ '::ffff:192.0.2.1', '192.0.2.0/24', 1 ],
);

foreach my $case (@cases) {
    my ( $ip, $net, $expected ) = @$case;
    is( Lemonldap::NG::Common::Safelib::isInNet6( $ip, $net ),
        $expected, "isInNet6('$ip', '$net')" );
}

is(
    Lemonldap::NG::Common::Safelib::ipInSubnet(
        '2001:db8::1', '2001:db9::/32', '2001:db8::/32'
    ),
    1,
    'ipInSubnet() accepts multiple networks'
);

# "public": every address outside the special-purpose ranges (#3974)
foreach my $case (
    [ '8.8.8.8',              ['public'],                  1 ],
    [ '2001:4860:4860::8888', ['PUBLIC'],                  1 ],
    [ '::ffff:8.8.8.8',       ['public'],                  1 ],
    [ '10.1.2.3',             ['public'],                  0 ],
    [ '::ffff:10.1.2.3',      ['public'],                  0 ],
    [ '127.0.0.1',            ['public'],                  0 ],
    [ 'fe80::1',              ['public'],                  0 ],
    [ 'garbage',              ['public'],                  0 ],
    [ '10.1.2.3',             [ 'public', '10.1.0.0/16' ], 1 ],
    [ '10.2.0.1',             [ 'public', '10.1.0.0/16' ], 0 ],
  )
{
    my ( $ip, $nets, $expected ) = @$case;
    is( Lemonldap::NG::Common::Safelib::ipInSubnet( $ip, @$nets ),
        $expected, "ipInSubnet('$ip', '" . join( "', '", @$nets ) . "')" );
}

# varIsInUri (#3891)
# [ uri, wanteduri, attribute, restricted, expected ]
my @uriCases = (

    # Documented behaviour
    [ '/check-auth/dwho',        '/check-auth/', 'dwho',    0, 1 ],
    [ '/check-auth/dwho/api',    '/check-auth/', 'dwho',    0, 1 ],
    [ '/check-auth/dwh',         '/check-auth/', 'dwho',    0, 0 ],
    [ '/check-auth/rtyler/',     '/check-auth/', 'rtyler/', 1, 1 ],
    [ '/check-auth/rtyler/api',  '/check-auth/', 'rtyler/', 1, 0 ],
    [ '/check-auth/rtyler',      '/check-auth/', 'rtyler/', 1, 0 ],
    [ '/check-auth/dwho/api',    '/check-auth/', 'dwho/',   0, 1 ],
    [ '/check-auth/dwho?a=b',    '/check-auth/', 'dwho',    1, 1 ],
    [ '/check-auth/dwho/?a=b/c', '/check-auth/', 'dwho/',   1, 1 ],

    # Query string is ignored
    [
        '/check-auth/rtyler/private?x=/check-auth/dwho',
        '/check-auth/', 'dwho', 0, 0
    ],
    [ '/check-auth/rtyler/?/check-auth/dwho/', '/check-auth/', 'dwho/', 1, 0 ],

    # Anchored
    [ '/other/check-auth/dwho', '/check-auth/', 'dwho', 0, 0 ],
    [ '/other/check-auth/dwho', '/check-auth/', 'dwho', 1, 0 ],

    # Whole path segment
    [ '/check-auth/dwhoever', '/check-auth/', 'dwho', 0, 0 ],

    # No regular expression
    [ '/check-auth/rtyler', '/check-auth/', '.*',      0, 0 ],
    [ '/check-auth/rtyler', '/check-auth/', 'dwho|.*', 0, 0 ],
    [ '/check-auth/rtyler', '/.*/',         'rtyler',  0, 0 ],
    [ '/check-auth/d.ho',   '/check-auth/', 'd.ho',    0, 1 ],
    [ '/check-auth/dwho',   '/check-auth/', 'd.ho',    0, 0 ],

    # Dot segments and encoded characters
    [ '/check-auth/dwho/../rtyler/',     '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho/..',             '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho/..;/rtyler/',    '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho\\..\\rtyler/',   '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho/%2e%2e/rtyler/', '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho%2F..%2Frtyler',  '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho/%252e%252e/x',   '/check-auth/', 'dwho',  0, 0 ],
    [ '/check-auth/dwho/./',             '/check-auth/', 'dwho/', 1, 0 ],
    [ '/check-auth/dwho/a..b',           '/check-auth/', 'dwho',  0, 1 ],

    # Missing values
    [ '/check-auth/dwho', '/check-auth/', '',     0, 0 ],
    [ '/check-auth/dwho', '/check-auth/', undef,  0, 0 ],
    [ undef,              '/check-auth/', 'dwho', 0, 0 ],
);

foreach my $case (@uriCases) {
    my ( $uri, $wanted, $attr, $restricted, $expected ) = @$case;
    is( (
            Lemonldap::NG::Common::Safelib::varIsInUri( $uri, $wanted, $attr,
                $restricted ) ? 1 : 0
        ),
        $expected,
        "varIsInUri('"
          . ( $uri // 'undef' )
          . "', '$wanted', '"
          . ( $attr // 'undef' )
          . "', $restricted)"
    );
}

done_testing();
