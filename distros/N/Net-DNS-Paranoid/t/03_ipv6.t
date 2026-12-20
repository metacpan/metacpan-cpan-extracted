use strict;
use warnings;
use Test::More;
use lib '.';
use lib 'lib';
use Net::DNS::Paranoid;
use t::MockResolver;

my $BAD = [ undef, 'DNS lookup resulted in bad host.' ];
my $BAD_AAAA = [ undef, 'Suspicious DNS results from AAAA record' ];

my $resolver = t::MockResolver->new;
sub add_record {
    my ($name, $type, @rdata) = @_;
    my $packet = Net::DNS::Packet->new;
    $packet->push(answer => Net::DNS::RR->new("$_")) for @rdata;
    $resolver->set_fake_record($name, $packet, $type);
}
add_record('dual.example.com',    'A',    'dual.example.com. 300 A 93.184.216.34');
add_record('dual.example.com',    'AAAA', 'dual.example.com. 300 AAAA 2606:2800:220:1:248:1893:25c8:1946');
add_record('dualbad.example.com', 'A',    'dualbad.example.com. 300 A 93.184.216.34');
add_record('dualbad.example.com', 'AAAA', 'dualbad.example.com. 300 AAAA ::1');
add_record('v6only.example.com',  'AAAA', 'v6only.example.com. 300 AAAA 2606:2800:220:1::1',
                                          'v6only.example.com. 300 AAAA 2606:2800:220:1::2');
add_record('mixed.example.com',   'AAAA', 'mixed.example.com. 300 AAAA 2606:2800:220:1::1',
                                          'mixed.example.com. 300 AAAA fd00::1');
add_record('mapped.example.com',  'AAAA', 'mapped.example.com. 300 AAAA ::ffff:7f00:1');
add_record('nat64.example.com',   'AAAA', 'nat64.example.com. 300 AAAA 64:ff9b::a9fe:a9fe');
add_record('alias.example.com',   'A',    'alias.example.com. 300 CNAME v6only.example.com.');
add_record('alias.example.com',   'AAAA', 'alias.example.com. 300 CNAME v6only.example.com.');
add_record('badalias.example.com', 'A',    'badalias.example.com. 300 CNAME mapped.example.com.');
add_record('badalias.example.com', 'AAAA', 'badalias.example.com. 300 CNAME mapped.example.com.');

my $dns = Net::DNS::Paranoid->new(resolver => $resolver);

subtest 'non-global IPv6 literals are blocked' => sub {
    for my $host (qw(
        ::
        ::1
        0:0:0:0:0:0:0:1
        ::ffff:127.0.0.1
        ::ffff:7f00:1
        ::ffff:169.254.169.254
        ::ffff:93.184.216.34
        ::127.0.0.1
        64:ff9b::7f00:1
        64:ff9b::a9fe:a9fe
        64:ff9b:1::1
        100::1
        fc00::1
        fd12:3456::1
        fe80::1
        febf::1
        fec0::1
        ff02::1
        ff0e::1
        2001::1
        2001:0:4136:e378:8000:63bf:3fff:fdd2
        2001:2::1
        2001:1ff::1
        2001:db8::1
        2002:7f00:1::1
        2002:a9fe:a9fe::1
        3fff::1
        3fff:fff::1
        4000::1
        e000::1
    )) {
        is_deeply( [ $dns->resolve($host) ], $BAD, $host );
    }
};

subtest 'malformed IPv6 literals are blocked' => sub {
    for my $host ('[::1]', '[2606:2800:220:1::1]', 'fe80::1%eth0',
                  '2606:2800:220:1::1%1', '1::2::3', '2606:2800:220:1:::1',
                  '12345::1', ':::') {
        is_deeply( [ $dns->resolve($host) ], $BAD, $host );
    }
};

subtest 'global unicast IPv6 literals are allowed and canonicalized' => sub {
    is_deeply( [ $dns->resolve('2606:2800:220:1:248:1893:25c8:1946') ],
        [ ['2606:2800:220:1:248:1893:25c8:1946'], undef ] );
    is_deeply( [ $dns->resolve('2606:2800:0220:0001:0000:0000:0000:0001') ],
        [ ['2606:2800:220:1::1'], undef ] );
    is_deeply( [ $dns->resolve('2A01:4F8::1') ], [ ['2a01:4f8::1'], undef ] );
    is_deeply( [ $dns->resolve('2001:200::1') ], [ ['2001:200::1'], undef ] );
    is_deeply( [ $dns->resolve('3fff:1000::1') ], [ ['3fff:1000::1'], undef ] );
};

subtest 'A records are preferred over AAAA records' => sub {
    is_deeply( [ $dns->resolve('dual.example.com') ],
        [ ['93.184.216.34'], undef ] );
};

subtest 'AAAA records are returned when there is no A record' => sub {
    is_deeply( [ $dns->resolve('v6only.example.com') ],
        [ ['2606:2800:220:1::1', '2606:2800:220:1::2'], undef ] );
    is_deeply( [ $dns->resolve('alias.example.com') ],
        [ ['2606:2800:220:1::1', '2606:2800:220:1::2'], undef ], 'via CNAME' );
};

subtest 'any bad AAAA record makes the lookup fail' => sub {
    is_deeply( [ $dns->resolve('mixed.example.com') ],  $BAD_AAAA, 'unique local' );
    is_deeply( [ $dns->resolve('mapped.example.com') ], $BAD_AAAA, 'IPv4-mapped loopback' );
    is_deeply( [ $dns->resolve('nat64.example.com') ],  $BAD_AAAA, 'NAT64 metadata address' );
    is_deeply( [ $dns->resolve('badalias.example.com') ], $BAD_AAAA, 'via CNAME' );
    is_deeply( [ $dns->resolve('dualbad.example.com') ], $BAD_AAAA,
        'even when there is a good A record' );
};

subtest 'blocked_hosts and whitelisted_hosts match IPv6 addresses' => sub {
    my $d = Net::DNS::Paranoid->new(
        resolver          => $resolver,
        blocked_hosts     => [ '2606:2800:220:1::2', qr/^2a01:04f8:/ ],
        whitelisted_hosts => [ 'fd00::1' ],
    );
    is_deeply( [ $d->resolve('2606:2800:220:1:0:0:0:2') ], $BAD, 'canonical form' );
    is_deeply( [ $d->resolve('2a01:4f8::1') ], $BAD, 'uncompressed form' );
    is_deeply( [ $d->resolve('v6only.example.com') ], $BAD_AAAA, 'from AAAA record' );
    is_deeply( [ $d->resolve('FD00:0::1') ], [ ['fd00::1'], undef ], 'whitelisted' );
};

done_testing;
