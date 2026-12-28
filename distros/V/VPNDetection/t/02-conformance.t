use strict;
use warnings;

use lib 't/lib';

use Test::More;
use Time::HiRes ();
use VPNDetection;
use VPNDetection::Error;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# The shared conformance corpus, asserted by every VPNDetection SDK in the same
# terms, so a Perl-only drift fails here rather than surfacing as two client
# libraries quietly disagreeing about one address.
my $corpus = VPNDetectionTest::corpus();

use constant CAPPED_MESSAGE =>
    "the organization's quota is used up; this answer has the basics";

my (%routes, @batch_sizes, @batch_sent);
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    if ($path eq '/batch') {
        push @batch_sizes, scalar @{ $c->req->json->{ips} || [] };
        push @batch_sent, @{ $c->req->json->{ips} || [] };
        return $c->render(json => batch_answer($c->req->json));
    }
    my $route = $routes{$path};
    return $c->render(json => { error => 'not a valid IP address' }, status => 400)
        unless $route;
    $c->res->headers->header($_ => $route->{headers}{$_}) for keys %{ $route->{headers} || {} };
    $c->render(json => $route->{body}, status => $route->{status} || 200);
});

# A POST /batch is answered the way the API answers one: every address the table
# knows is a result if its route is a 200 and an entry error otherwise, and an
# unknown address is the 400 the API gives a string that is not one. One call
# however many addresses, which is what the request counts measure.
sub batch_answer {
    my ($body) = @_;
    my $ips = ref $body eq 'HASH' && ref $body->{ips} eq 'ARRAY' ? $body->{ips} : [];
    my (%results, %errors);
    for my $ip (@$ips) {
        my $route = $routes{"/$ip"};
        if (!$route) {
            $errors{$ip} = { status => 400, error => 'not a valid IP address' };
        }
        elsif (($route->{status} || 200) == 200) {
            $results{$ip} = $route->{body};
        }
        else {
            $errors{$ip} = { status => $route->{status}, error => $route->{body}{error} };
        }
    }
    return { results => \%results, errors => \%errors };
}

sub client {
    return VPNDetection->new(base_url => $origin->url, @_);
}

sub serve {
    %routes = ();
    @batch_sizes = ();
    @batch_sent = ();
    for my $route (@_) {
        $routes{"/$route->{ip}"} = $route;
    }
    $origin->reset;
}

subtest 'a bogon is answered locally in the widest shape' => sub {
    serve();
    # Evaluated, so a bogon that reached the network fails at the count rather
    # than ending the file with the refusal the origin gives it.
    my $result = eval { client()->lookup('10.0.0.1') };

    is($origin->count, 0, 'a bogon must not reach the network');
    ok($result, 'and is answered') or return;
    is($result->ip, '10.0.0.1', 'the address comes back');
    is($result->is_bogon, 1, 'marked as computed rather than served');
    for my $flag (@{ $corpus->{bogonResponse}{flagsFalse} }) {
        ok($result->has($flag), "$flag is present");
        is($result->$flag, 0, "$flag is false");
    }
    for my $object (@{ $corpus->{bogonResponse}{emptyObjects} }) {
        ok($result->has($object), "$object is present");
        is_deeply($result->$object, {}, "$object is empty");
    }
    for my $object (qw(location asn company abuse web hostname)) {
        ok($result->has($object), "$object is present");
        is_deeply($result->$object, $corpus->{bogonResponse}{$object}, "$object carries every key, empty");
    }
};

# Every member a lookup case's `expect` may compare whole. A key the runner reads
# nowhere fails the case rather than passing it unread.
my @COMPARED = qw(
    vpn hosting resproxy dcproxy mobproxy ispproxy pubproxy bot carrier satellite ssh smtp web dns_resolver bittorrent
    location asn company hostname abuse
);
my %READ = map { $_ => 1 } qw(ip isBogon present absent emptyPresent raises heldAbsent), @COMPARED;

subtest 'lookup preserves absent-versus-false across every plan shape' => sub {
    for my $case (@{ $corpus->{lookup} }) {
        serve({ ip => $case->{body}{ip}, status => $case->{status}, body => $case->{body} });
        my $expect = $case->{expect};
        my $result = eval { client()->lookup($case->{body}{ip}) };
        my $error = $@;
        if ($expect->{raises}) {
            # A capped answer raises, and the error carries the answer as its result.
            my $raises = $expect->{raises};
            ok(!defined $result, "$case->{name}: the call raised");
            isa_ok($error, 'VPNDetection::Error', "$case->{name}: error type") or next;
            is($error->kind, $raises->{kind}, "$case->{name}: raises $raises->{kind}");
            is($error->retryable, $raises->{retryable} ? 1 : 0, "$case->{name}: retryable");
            is($error->status, $raises->{status}, "$case->{name}: status");
            is($error->message, CAPPED_MESSAGE, "$case->{name}: message");
            isa_ok($error->result, 'VPNDetection::Result', "$case->{name}: result") or next;
            $result = $error->result;
        }
        else {
            ok(defined $result, "$case->{name}: the call answered") or diag($error);
            ok(!ref $error, "$case->{name}: and raised nothing");
        }
        my @unread = sort grep { !$READ{$_} } keys %$expect;
        is_deeply(\@unread, [], "$case->{name}: the runner reads every key it expects");

        is($result->ip, $expect->{ip}, "$case->{name}: ip");
        is($result->is_bogon, $expect->{isBogon} ? 1 : 0, "$case->{name}: is_bogon");

        for my $field (sort keys %{ $expect->{present} || {} }) {
            my $want = $expect->{present}{$field} ? 1 : 0;
            ok($result->has($field), "$case->{name}: $field was served");
            is($result->$field, $want, "$case->{name}: $field is $want");
        }
        for my $field (@{ $expect->{absent} || [] }) {
            is($result->has($field), 0, "$case->{name}: $field is ABSENT, not false");
            is($result->$field, undef, "$case->{name}: $field reads as undef");
            ok(!exists $result->{$field}, "$case->{name}: $field has no key at all");
        }
        for my $field (@{ $expect->{emptyPresent} || [] }) {
            ok($result->has($field), "$case->{name}: $field was served");
            is_deeply($result->$field, {}, "$case->{name}: $field is present and empty");
        }
        # A held member reads as the language's absence: no key, undef, never 0 or ''.
        for my $path (@{ $expect->{heldAbsent} || [] }) {
            my ($head, @rest) = split /\./, $path;
            my $holder = $result->has($head) ? $result->$head : undef;
            if (@rest) {
                ok(ref $holder eq 'HASH' && !exists $holder->{ $rest[0] }, "$case->{name}: $path has no key at all");
                is(ref $holder eq 'HASH' ? $holder->{ $rest[0] } : 'no parent', undef, "$case->{name}: $path reads as undef");
            }
            else {
                is($result->has($head), 0, "$case->{name}: $path is not served");
                is($result->$head, undef, "$case->{name}: $path reads as undef, never false");
            }
        }
        for my $object (@COMPARED) {
            next unless exists $expect->{$object};
            ok($result->has($object), "$case->{name}: $object was served");
            is_deeply($result->$object, $expect->{$object}, "$case->{name}: $object");
        }
    }
};

subtest 'a 429 is classified by Retry-After, not by its status' => sub {
    for my $case (@{ $corpus->{errors} }) {
        serve({
            ip => '1.1.1.1', status => $case->{status},
            body => $case->{body}, headers => $case->{headers},
        });
        # No retries, so a retryable failure surfaces rather than looping.
        my $result = eval { client(retries => 0)->lookup('1.1.1.1') };
        my $error = $@;

        ok(!defined $result, "$case->{name}: the call failed");
        isa_ok($error, 'VPNDetection::Error', "$case->{name}: error type");
        is($error->kind, $case->{expect}{kind}, "$case->{name}: kind");
        is($error->retryable, $case->{expect}{retryable} ? 1 : 0, "$case->{name}: retryable");
        is($error->message, $case->{expect}{message}, "$case->{name}: message")
            if defined $case->{expect}{message};
        is($error->retry_after, $case->{expect}{retryAfterSeconds}, "$case->{name}: retry_after")
            if defined $case->{expect}{retryAfterSeconds};
    }
};

subtest 'batch dedupes, short-circuits bogons and keys by address' => sub {
    my $case = VPNDetectionTest::batch_case('dedup-bogon-and-order-free-keying');
    serve(
        { ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } },
        { ip => '8.8.8.8', body => { ip => '8.8.8.8', is_vpn => \0 } },
    );
    my $answers = client()->lookup_batch($case->{input});

    # Perl hashes carry no insertion order, so the corpus's key claim is a SET.
    is_deeply([sort keys %$answers], [sort @{ $case->{expect}{keys} }], 'keyed by address');
    is($origin->count, $case->{expect}{httpRequests}, 'duplicates collapsed to one request');
    # The keys collapse duplicates whatever was sent, and one chunk is one request
    # however many times an address is in it, so only the body shows a duplicate.
    is_deeply([sort @batch_sent], ['1.1.1.1', '8.8.8.8'], 'carrying each servable address once');
    for my $ip (@{ $case->{expect}{bogonKeys} }) {
        is($answers->{$ip}->is_bogon, 1, "$ip was answered locally");
    }
};

subtest 'one bad address does not lose the rest of the batch' => sub {
    my $case = VPNDetectionTest::batch_case('partial-failure-does-not-fail-the-batch');
    serve({ ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } });
    my $answers = client(retries => 0)->lookup_batch($case->{input});

    is_deeply([sort keys %$answers], [sort @{ $case->{expect}{keys} }], 'every address is keyed');
    for my $ip (@{ $case->{expect}{errorKeys} }) {
        isa_ok($answers->{$ip}, 'VPNDetection::Error', "$ip carries its error");
        is($answers->{$ip}->kind, $case->{expect}{errorKinds}{$ip}, "$ip is $case->{expect}{errorKinds}{$ip}");
    }
    is($answers->{'1.1.1.1'}->is_vpn, 0, 'the good address still answered');
};

subtest 'a cache hit issues no second request' => sub {
    my $case = VPNDetectionTest::batch_case('cache-hit-issues-no-second-request');
    serve({ ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } });
    my $client = client();
    $client->lookup_batch($case->{input}) for 1 .. $case->{repeat};

    is($origin->count, $case->{expect}{httpRequests}, 'the second batch was served from cache');
};

subtest 'a large batch is sent in chunks of a thousand' => sub {
    my $case = VPNDetectionTest::batch_case('chunks-of-one-thousand');
    serve(map { +{ ip => $_, body => { ip => $_, is_vpn => \0 } } } @{ $case->{input} });
    my $answers = client(cache_size => 0)->lookup_batch($case->{input});

    is(scalar keys %$answers, $case->{expect}{keyCount}, 'every address is keyed once');
    is($origin->count, $case->{expect}{httpRequests}, 'one request per chunk of 1000');
    is($answers->{$_}->ip, $_, "$_ answered for itself") for @{ $case->{input} }[0, 999, 1000];
};

subtest 'an uncapped batch is chunked and answers every address once' => sub {
    # Chunking to the endpoint's 1000 is the library's job, so a batch has no cap
    # of its own: never a refusal, and one POST per chunk.
    my $case = VPNDetectionTest::batch_case('uncapped-input-is-chunked');
    serve(map { +{ ip => $_, body => { ip => $_, is_vpn => \0 } } } @{ $case->{input} });
    my $answers = eval { client(cache_size => 0)->lookup_batch($case->{input}) } || {};

    is($@, '', 'the batch is not refused');
    is_deeply([$origin->paths], [('/batch') x $case->{expect}{httpRequests}], 'one POST per chunk');
    is_deeply([sort { $a <=> $b } @batch_sizes], [500, 1000, 1000], 'of at most 1000 addresses each');
    is(scalar keys %$answers, $case->{expect}{keyCount}, 'every address is keyed once');
    my @answered = grep {
        ref $answers->{$_} eq 'VPNDetection::Result' && $answers->{$_}->ip eq $_
    } @{ $case->{input} };
    is(scalar @answered, $case->{expect}{keyCount}, 'each one answered for itself');
};

# A per-entry failure carries no headers, so its 429 can only be a spent
# quota, and a 500 is the server's; neither is retried per entry, because
# retries belong to the call and the call succeeded.
subtest 'an entry error is classified by its status' => sub {
    my $case = VPNDetectionTest::batch_case('an-entry-error-is-classified-by-its-status');
    serve(
        { ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } },
        { ip => '8.8.8.8', status => 429, body => { error => 'overage cap reached; raise or remove it in Billing' } },
        { ip => '9.9.9.9', status => 500, body => { error => 'lookup failed' } },
    );
    my $answers = client(retries => 3)->lookup_batch($case->{input});

    is_deeply([sort keys %$answers], [sort @{ $case->{expect}{keys} }], 'every address is keyed');
    for my $ip (sort keys %{ $case->{expect}{errorKinds} }) {
        isa_ok($answers->{$ip}, 'VPNDetection::Error', "$ip carries its error");
        is($answers->{$ip}->kind, $case->{expect}{errorKinds}{$ip}, "$ip is $case->{expect}{errorKinds}{$ip}");
        is($answers->{$ip}->status, $routes{"/$ip"}{status}, "$ip keeps the status its entry gave");
        is($answers->{$ip}->message, $routes{"/$ip"}{body}{error}, "$ip says why in the entry's words");
    }
    is($origin->count, $case->{expect}{httpRequests}, 'the call was made once and no entry was retried');
};

subtest 'a capped entry is that entry\'s error and the batch returns' => sub {
    my $case = VPNDetectionTest::batch_case('a-capped-entry-is-that-entrys-error');
    serve(map { +{ ip => $_, body => $case->{served}{$_} } } sort keys %{ $case->{served} });
    my $answers = client(retries => 3)->lookup_batch($case->{input});

    is_deeply([sort keys %$answers], [sort @{ $case->{expect}{keys} }], 'every address is keyed');
    my %error = map { $_ => 1 } @{ $case->{expect}{errorKeys} };
    for my $ip (@{ $case->{expect}{keys} }) {
        next if $error{$ip};
        isa_ok($answers->{$ip}, 'VPNDetection::Result', "$ip is answered");
    }
    for my $ip (@{ $case->{expect}{errorKeys} }) {
        my $entry = $answers->{$ip};
        isa_ok($entry, 'VPNDetection::Error', "$ip carries its error") or next;
        is($entry->kind, $case->{expect}{errorKinds}{$ip}, "$ip is $case->{expect}{errorKinds}{$ip}");
        is($entry->retryable, $case->{expect}{errorRetryable}{$ip} ? 1 : 0, "$ip is not retryable");
        is($entry->status, $case->{expect}{errorStatus}{$ip}, "$ip keeps the status 200");
        is($entry->message, CAPPED_MESSAGE, "$ip says the answer has the basics");
        isa_ok($entry->result, 'VPNDetection::Result', "$ip result");
        is($entry->result->ip, $case->{expect}{errorResultIp}{$ip}, "$ip result is its own answer");
    }
    is($origin->count, $case->{expect}{httpRequests}, 'one request, nothing retried');
};

subtest 'a capped answer raises again from the cache, held for a minute at most' => sub {
    my $case = VPNDetectionTest::batch_case('a-capped-answer-raises-again-from-cache');
    serve(map { +{ ip => $_, body => $case->{served}{$_} } } sort keys %{ $case->{served} });
    my $ip = $case->{input}[0];

    my $batches = client();
    my @rounds;
    for (1 .. $case->{repeat}) {
        my $entry = $batches->lookup_batch($case->{input})->{$ip};
        push @rounds, $entry;
        isa_ok($entry, 'VPNDetection::Error', "batch round $_: the entry") or next;
        is($entry->kind, $case->{expect}{errorKinds}{$ip}, "batch round $_: $case->{expect}{errorKinds}{$ip}");
        isa_ok($entry->result, 'VPNDetection::Result', "batch round $_: result");
    }
    is($origin->count, $case->{expect}{httpRequests}, 'the repeat was served from the cache');
    my $left = ($batches->{cache}->expiry($ip) // 0) - Time::HiRes::time();
    cmp_ok($left, '<=', $case->{expect}{maxTtlSeconds}, "held at most $case->{expect}{maxTtlSeconds} s under a 3600 s TTL");

    $origin->reset;
    my $lookups = client();
    for (1 .. $case->{repeat}) {
        my $result = eval { $lookups->lookup($ip) };
        my $error = $@;
        ok(!defined $result, "lookup round $_: no answer returned");
        is(ref $error && $error->kind, $case->{expect}{errorKinds}{$ip}, "lookup round $_: raised, fresh or cached");
    }
    is($origin->count, $case->{expect}{httpRequests}, 'one request for the lookups too');
};

subtest 'two clients never share a cached answer' => sub {
    serve({ ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } });
    client(api_key => 'key-a')->lookup('1.1.1.1');
    client(api_key => 'key-b')->lookup('1.1.1.1');

    # Two keys can be on different plans and so entitled to different fields; a
    # shared cache would serve one of them the other's shape.
    is($origin->count, 2, 'each client asked for itself');
};

subtest 'caching can be turned off' => sub {
    serve({ ip => '1.1.1.1', body => { ip => '1.1.1.1', is_vpn => \0 } });
    my $client = client(cache_size => 0);
    $client->lookup('1.1.1.1');
    $client->lookup('1.1.1.1');

    is($origin->count, 2, 'cache_size 0 disables the cache');
};

subtest 'an error is never cached' => sub {
    serve({ ip => '1.1.1.1', status => 500, body => { error => 'lookup failed' } });
    my $client = client(retries => 0);
    eval { $client->lookup('1.1.1.1') };
    eval { $client->lookup('1.1.1.1') };

    is($origin->count, 2, 'the second call asked again');
};

# A server listening on :: sees every IPv4 visitor as ::ffff:a.b.c.d. Read whole
# that is inside ::ffff:0:0/96, so an SDK that did not unmap answered each one
# locally as a bogon and never asked.
subtest 'an IPv4-mapped address is the IPv4 address it carries' => sub {
    for my $case (@{ $corpus->{ipv4Mapped} }) {
        my ($ip, $carries) = @$case{qw(ip carries)};
        serve({ ip => $carries, body => { ip => $carries, is_vpn => \1 } });
        my $client = client();
        is($client->is_bogon($ip), $case->{expect} ? 1 : 0, "$ip: is_bogon ($case->{why})");

        my $result = eval { $client->lookup($ip) };
        is($result && $result->ip, $carries, "$ip: the answer names $carries");
        if ($case->{expect}) {
            is($result && $result->is_bogon, 1, "$ip: answered locally");
            is($origin->count, 0, "$ip: with no request");
            next;
        }
        is_deeply([$origin->paths], ["/$carries"], "$ip: sent as $carries");
        $client->lookup($carries);
        is($origin->count, 1, "$ip: a lookup of $carries is then a cache hit");

        # The mapped form alone: asked beside its plain form, a batch that sent
        # the address as given would still have been answered for the plain one.
        $origin->reset;
        @batch_sent = ();
        my $answers = client(retries => 0)->lookup_batch([$ip]);
        my $answer = $answers->{$ip};
        is_deeply([keys %$answers], [$ip], "$ip: a batch keys the answer as asked");
        is($answer && $answer->can('ip') && $answer->ip, $carries, "$ip: and answers it as $carries");
        is_deeply(\@batch_sent, [$carries], "$ip: the batch sent $carries alone");
    }
};

# The answer as served: list and downloads unwrap their envelope, so it is put
# back under its wire name for the corpus's paths, which are wire names
# throughout, a number indexing a list.
my %vocabulary_calls = (
    myEntitlement => ['/api/v1/entitlement', sub { $_[0]->my_entitlement }],
    listDatabases => ['/api/v1/database/list', sub { { databases => $_[0]->database->list } }],
    listDownloads => ['/api/v1/database/downloads', sub { { downloads => $_[0]->database->downloads } }],
);

subtest 'a closed vocabulary hands back a value it was not built with' => sub {
    my $cases = $corpus->{vocabulary}{cases};
    ok(@$cases >= 6, 'the corpus carries a case per vocabulary');
    for my $case (@$cases) {
        # A lookup's case names the address it asks about.
        my ($path, $call) = $case->{call} eq 'lookup'
            ? ("/$case->{target}", sub { $_[0]->lookup($case->{target}) })
            : @{ $vocabulary_calls{ $case->{call} } };
        %routes = ($path => { body => $case->{answer} });
        $origin->reset;
        my $answer = eval { $call->(client(retries => 0)) };
        ok($answer, "$case->{name}: the answer reads") or diag($@), next;
        for my $member (sort keys %{ $case->{expect} }) {
            my $value = $answer;
            $value = ref $value eq 'ARRAY' ? $value->[$_] : $value->{$_} for split /\./, $member;
            is($value, $case->{expect}{$member}, "$case->{name}: $member");
        }
    }
};

done_testing();
