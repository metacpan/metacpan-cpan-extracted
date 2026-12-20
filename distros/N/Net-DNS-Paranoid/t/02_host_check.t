use strict;
use warnings;
use Test::More;
use lib '.';
use lib 'lib';
use Net::DNS::Paranoid;
use t::MockResolver;

my $resolver = t::MockResolver->new;
for my $name (qw(blocked.example.com x.dev.example.com)) {
    my $packet = Net::DNS::Packet->new;
    $packet->push(answer => Net::DNS::RR->new("$name. 300 A 93.184.216.34"));
    $resolver->set_fake_record($name, $packet);
}

my $dns = Net::DNS::Paranoid->new(
    resolver      => $resolver,
    blocked_hosts => [ 'blocked.example.com', qr{\.dev\.example\.com$} ],
);

subtest 'blocked_hosts matches names with a trailing dot' => sub {
    for my $host (qw(
        blocked.example.com.
        blocked.example.com..
        BLOCKED.example.com.
        x.dev.example.com.
    )) {
        is_deeply( [ $dns->resolve($host) ],
            [ undef, 'DNS lookup resulted in bad host.' ], $host );
    }
};

subtest 'special-purpose IPv4 ranges are blocked' => sub {
    for my $ip (qw(
        100.64.0.1
        100.100.100.200
        100.127.255.255
        192.0.0.192
        198.18.0.1
        198.19.255.255
        198.51.100.1
        203.0.113.1
        240.0.0.1
        255.255.255.254
        255.255.255.255
    )) {
        is_deeply( [ $dns->resolve($ip) ],
            [ undef, 'DNS lookup resulted in bad host.' ], $ip );
    }
};

subtest 'neighbours of the blocked ranges are allowed' => sub {
    for my $ip (qw(100.63.255.255 100.128.0.0 198.17.255.255 198.20.0.0 223.255.255.255)) {
        is_deeply( [ $dns->resolve($ip) ], [ [$ip], undef ], $ip );
    }
};

subtest 'the timeout passed to resolve() is used' => sub {
    my $now = time();
    cmp_ok( $dns->_time_remain($now, 3), '<=', 3 );
    cmp_ok( $dns->_time_remain($now - 10, 3), '<=', 0 );
    cmp_ok( $dns->_time_remain($now), '>', 3, 'falls back to $self->timeout' );
};

done_testing;
