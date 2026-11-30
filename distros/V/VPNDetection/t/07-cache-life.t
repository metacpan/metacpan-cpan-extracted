use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(false true);
use Test::More;
use Time::HiRes ();
use VPNDetection;
use VPNDetectionTest::Origin;

# A capped answer can change as soon as the organization's plan or cap does, or
# the UTC day turns, so it is cached for a minute at most rather than for the
# client's TTL, and every hit on it raises again.

my %FLAGS = (
    '45.83.91.1' => {},
    '45.83.91.2' => { cap_reached => false },
    '45.83.91.4' => { cap_reached => true },
);

sub answer {
    my ($ip) = @_;
    return { ip => $ip, is_vpn => false, %{ $FLAGS{$ip} } };
}

my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    if ($path eq '/batch') {
        my @ips = @{ $c->req->json->{ips} };
        return $c->render(json => { results => { map { ($_ => answer($_)) } @ips }, errors => {} });
    }
    (my $ip = $path) =~ s{^/}{};
    $c->render(json => answer($ip));
});

my @CASES = (
    ['45.83.91.1', 3600, 3600],
    ['45.83.91.2', 3600, 3600],
    ['45.83.91.4', 3600, 60],
    ['45.83.91.4', 5, 5],
    ['45.83.91.1', 5, 5],
);

for my $how (qw(lookup lookup_batch)) {
    subtest "$how: each answer is cached as long as its flags allow" => sub {
        for my $case (@CASES) {
            my ($ip, $ttl, $want) = @$case;
            my $client = VPNDetection->new(base_url => $origin->url, cache_ttl => $ttl);

            my $before = Time::HiRes::time();
            if ($how eq 'lookup') {
                # A capped answer raises, and is cached all the same.
                eval { $client->lookup($ip) };
            } else {
                $client->lookup_batch([$ip, '45.83.91.1']);
            }
            my $after = Time::HiRes::time();
            my $expires = $client->{cache}->expiry($ip);

            ok(defined $expires, "$ip under a $ttl s TTL is cached");
            cmp_ok($expires, '>=', $before + $want, "$ip under a $ttl s TTL lives at least $want s");
            cmp_ok($expires, '<=', $after + $want, "$ip under a $ttl s TTL lives at most $want s");
        }
    };
}

subtest 'a capped answer is still cached, so a repeat sends nothing and raises again' => sub {
    $origin->reset;
    my $client = VPNDetection->new(base_url => $origin->url);

    eval { $client->lookup('45.83.91.4') };
    my $first = $@;
    my $again = eval { $client->lookup('45.83.91.4') };
    my $error = $@;

    ok(!defined $again, 'the repeat returns no answer');
    is(ref $error && $error->kind, 'quota_exceeded', 'it raises quota_exceeded again');
    is(ref $error && $error->result && $error->result->cap_reached, 1, 'carrying the capped answer');
    is(ref $first && ref $error && $first->result == $error->result ? 1 : 0, 1, 'the one cached answer');
    is($origin->count, 1, 'one request');
};

done_testing;
