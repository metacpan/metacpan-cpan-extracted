use strict;
use warnings;

use lib 't/lib';

use Test::More;
use InternetData 'is_bogon';
use InternetDataTest;

my $cases = InternetDataTest::corpus()->{isBogon};
plan tests => 2 * @$cases + 6;

# Membership cases, plus boundary pairs that pin the prefix WIDTH, so a mask one
# bit too wide or too narrow fails here rather than in production.
my $client = InternetData->new;
for my $case (@$cases) {
    my $want = $case->{expect} ? 1 : 0;
    is(is_bogon($case->{ip}), $want, "$case->{ip} ($case->{why})");
    is($client->is_bogon($case->{ip}), $want, "$case->{ip} via the client");
}

is(is_bogon('10.0.0.0/8'), 0, 'a CIDR is not an address');
is(is_bogon('notanip'), 0, 'junk is not a bogon');
is(is_bogon(''), 0, 'the empty string is not a bogon');
my $bogon = InternetData::Bogon::bogon_result('10.0.0.1');
is_deeply([$bogon->is_ispproxy, $bogon->ispproxy], [0, {}], 'a bogon is no ISP proxy, and its detail is empty');
is_deeply([$bogon->is_place, $bogon->place], [0, {}], 'a bogon serves no place, and its detail is empty');
is(InternetData::is_bogon('::ffff:10.0.0.1'), 1,
    'a mapped address is judged as the IPv4 address it carries');
