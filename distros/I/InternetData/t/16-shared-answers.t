use strict;
use warnings;

use lib 't/lib';

use Mojo::Util ();
use Test::More;
use Time::HiRes ();
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# The shared cases of what every client of the API reads the same way: text that is
# no address, a 429's Retry-After, and a 200 whose body is not the answer.

my $corpus = InternetDataTest::corpus();
my ($retry_after, $text);
my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    if ($c->req->method eq 'POST') {
        my $refused = { status => 400, error => 'not a valid IP address, AS number or domain' };
        return $c->render(json => { results => {}, errors => { map { ($_ => $refused) } @{ $c->req->json->{ips} } } });
    }
    # The corpus is decoded, so its text is written back as the bytes it came as.
    return $c->render(data => Mojo::Util::encode('UTF-8', $text), format => 'json') if defined $text;
    $c->res->headers->header('Retry-After' => $retry_after) if defined $retry_after;
    $c->render(status => $corpus->{retryAfter}{status}, json => $corpus->{retryAfter}{body});
});

sub client {
    return InternetData->new(base_url => $origin->url, retries => 1, cache_size => 0, timeout => 5);
}

# One lookup with one retry: what it came to, the requests it took and how long.
sub lookup {
    my ($address) = @_;
    $origin->reset;
    my $client = client();
    my $started = Time::HiRes::time();
    my $answer = eval { $client->lookup($address) };
    my $error = $@;
    return ($answer, $error, $origin->count, Time::HiRes::time() - $started);
}

subtest 'notAddresses' => sub {
    my $not = $corpus->{notAddresses};
    my $want = $not->{expect}{messageStarts} . 'lookup_asn, and a domain with lookup_domain';
    for my $address (@{ $not->{texts} }) {
        my (undef, $error, $sent) = lookup($address);
        my $name = "notAddresses/'$address'";
        is(ref $error && $error->kind, $not->{expect}{kind}, "$name: kind");
        is(ref $error && $error->retryable, $not->{expect}{retryable} ? 1 : 0, "$name: retryable");
        is($sent, $not->{expect}{requests}, "$name: requests");
        is(ref $error && $error->message, $want, "$name: a message that holds no text of the caller's");
    }

    # A batch still sends such an entry, and its error comes back under it.
    my @sent = grep { length } @{ $not->{texts} };
    $origin->reset;
    my $answers = client()->lookup_batch(\@sent);
    is($origin->count, 1, 'a batch sends them');
    is_deeply([sort grep { ref $answers->{$_} && ($answers->{$_}->status // 0) == 400 } keys %$answers],
        [sort @sent], 'and each carries its own error');
};

subtest 'retryAfter' => sub {
    $text = undef;
    my %want = (wait => ['rate_limited', 2], backoff => ['rate_limited', 2], quota => ['quota_exceeded', 1]);
    ok(@{ $corpus->{retryAfter}{cases} }, 'the cases are there');
    for my $case (@{ $corpus->{retryAfter}{cases} }) {
        $retry_after = $case->{value};
        my ($kind, $requests) = @{ $want{ $case->{expect} } };
        my (undef, $error, $sent, $seconds) = lookup('8.8.8.8');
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
        my ($answer, $error) = lookup('146.70.116.130');
        ok($answer, "unreadable/$case->{name}: the control answers") or diag("$error");
    }
    ok(@{ $unreadable->{cases} }, 'the cases are there');
    for my $case (@{ $unreadable->{cases} }) {
        $text = $case->{text};
        my ($answer, $error, $sent) = lookup('146.70.116.130');
        my $name = "unreadable/$case->{name}";
        ok(!defined $answer, "$name: answered, want $unreadable->{expect}{kind}") or next;
        is(ref $error && $error->kind, $unreadable->{expect}{kind}, "$name: kind");
        is(ref $error && $error->retryable, $unreadable->{expect}{retryable} ? 1 : 0, "$name: retryable");
        is(ref $error && $error->status, $unreadable->{status}, "$name: status");
        is($sent, 2, "$name: retried");
    }
};

done_testing();
