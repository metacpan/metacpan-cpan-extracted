use strict;
use warnings;

use lib 't/lib';

use Test::More;
use Time::HiRes ();
use VPNDetection;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# The shared cases of what every client of the API reads the same way: a 429's
# Retry-After, and a 200 whose body is not the answer.

my $corpus = VPNDetectionTest::corpus();
my ($retry_after, $text);
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    return $c->render(data => $text, format => 'json') if defined $text;
    $c->res->headers->header('Retry-After' => $retry_after);
    $c->render(status => $corpus->{retryAfter}{status}, json => $corpus->{retryAfter}{body});
});

# One lookup with one retry: what it came to, the requests it took and how long.
sub lookup {
    $origin->reset;
    my $client = VPNDetection->new(base_url => $origin->url, retries => 1, cache_size => 0);
    my $started = Time::HiRes::time();
    my $answer = eval { $client->lookup('8.8.8.8') };
    my $error = $@;
    return ($answer, $error, $origin->count, Time::HiRes::time() - $started);
}

subtest 'retryAfter' => sub {
    my %want = (wait => ['rate_limited', 2], backoff => ['rate_limited', 2], quota => ['quota_exceeded', 1]);
    for my $case (@{ $corpus->{retryAfter}{cases} }) {
        $retry_after = $case->{value};
        my ($kind, $requests) = @{ $want{ $case->{expect} } };
        my (undef, $error, $sent, $seconds) = lookup();
        my $name = "retryAfter/$case->{value}";
        is(ref $error && $error->kind, $kind, "$name: $kind");
        is($sent, $requests, "$name: requests");
        cmp_ok($seconds, '<', 10, "$name: never the header's own time");
    }
};

subtest 'unreadable' => sub {
    my $unreadable = $corpus->{unreadable};
    for my $case (@{ $unreadable->{controls} }) {
        $text = $case->{text};
        my ($answer, $error) = lookup();
        ok($answer, "unreadable/$case->{name}: the control answers") or diag("$error");
    }
    for my $case (@{ $unreadable->{cases} }) {
        $text = $case->{text};
        my ($answer, $error, $sent) = lookup();
        my $name = "unreadable/$case->{name}";
        ok(!defined $answer, "$name: answered, want $unreadable->{expect}{kind}") or next;
        is(ref $error && $error->kind, $unreadable->{expect}{kind}, "$name: kind");
        is(ref $error && $error->retryable, $unreadable->{expect}{retryable} ? 1 : 0, "$name: retryable");
        is(ref $error && $error->status, $unreadable->{status}, "$name: status");
        is($sent, 2, "$name: retried");
    }
};

subtest 'a null list inside a detail object is unreadable too' => sub {
    for my $case ([bot => 'agents'], [bot => 'categories'], [pubproxy => 'protocols'], [bittorrent => 'clients']) {
        my ($detail, $member) = @$case;
        $text = qq({"ip":"8.8.8.8","$detail":{"$member":null}});
        my ($answer, $error, $sent) = lookup();
        my $name = "$detail.$member of null";
        ok(!defined $answer, "$name: the call fails") or next;
        is(ref $error && $error->kind, 'server_error', "$name: server_error");
        is($sent, 2, "$name: retried");

        $text = qq({"ip":"8.8.8.8","$detail":{"$member":[]}});
        ($answer) = lookup();
        ok($answer, "$detail.$member empty: answered");
    }
};

done_testing();
