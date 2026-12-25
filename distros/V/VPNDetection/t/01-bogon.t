use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection 'is_bogon';
use VPNDetectionTest;

my $cases = VPNDetectionTest::corpus()->{isBogon};
plan tests => 2 * @$cases + 13;

# Membership cases, plus boundary pairs that pin the prefix WIDTH, so a mask one
# bit too wide or too narrow fails here rather than in production.
my $client = VPNDetection->new;
for my $case (@$cases) {
    my $want = $case->{expect} ? 1 : 0;
    is(is_bogon($case->{ip}), $want, "$case->{ip} ($case->{why})");
    is($client->is_bogon($case->{ip}), $want, "$case->{ip} via the client");
}

is(is_bogon('10.0.0.0/8'), 0, 'a CIDR is not an address');
is(is_bogon('notanip'), 0, 'junk is not a bogon');
is(is_bogon(''), 0, 'the empty string is not a bogon');
is(VPNDetection::is_bogon('::ffff:10.0.0.1'), 1,
    'a mapped address is judged as the IPv4 address it carries');

# inet_pton stops at a NUL, so what came before one was judged as the address.
for my $text ("10.0.0.1\0x", "10.0.0.1\0", "::1\0x", "::ffff:10.0.0.1\0x", "fe80::1%eth0\0x") {
    (my $shown = $text) =~ s/\0/\\0/g;
    is(is_bogon($text), 0, "$shown holds a NUL, so it is no address");
}

# What lookup takes: an object that prints as an address, and no other reference.
package Address {
    sub new { my ($class, $text) = @_; return bless \$text, $class }
    use overload '""' => sub { ${ $_[0] } }, fallback => 1;
}
is(eval { is_bogon(Address->new('10.0.0.1')) }, 1, 'an object that prints as a bogon is one');
is(eval { $client->is_bogon(Address->new('8.8.8.8')) }, 0, 'and one that prints as a public address is not');
ok(!eval { is_bogon(['10.0.0.1']); 1 }, 'any other reference is refused');
like($@, qr/\Ais_bogon: expected an IP address/, 'by name');
