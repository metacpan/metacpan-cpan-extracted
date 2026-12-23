use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# A key past its organization's quota gets the basics: no `is_vpn`, no AS
# `type`, and `cap_reached` true. Such an answer raises `quota_exceeded` in a
# lookup, my_ip and a batch entry alike, carrying the basics as its `result`, and
# there `is_vpn` reads as absent: the key is not in the hash and the reader gives
# undef. One that is served still reads as served, and a null or a wrong type is
# still a retried server_error. A lookup with no key past its address's quota is
# a 429 without Retry-After, sent once, with the API's own words.

my $basics = {
    ip => '9.9.9.9', is_relay => \0, is_tor => \0, is_anycast => \0, cap_reached => \1,
    asn => { asn => 9009, name => 'M247 Europe SRL', domain => 'm247global.com', prefix => '146.70.116.0/24',
        country => 'US', rpki_status => 'valid' },
};
my $full = { %$basics, is_vpn => \1, cap_reached => \0 };

my $body;
my $origin = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => $body) });
my $client = VPNDetection->new(base_url => $origin->url, retries => 1);

# The basics a capped call raised, or the error that says why not.
sub basics_of {
    my ($error) = @_;
    return undef unless ref $error && $error->isa('VPNDetection::Error') && $error->kind eq 'quota_exceeded';
    return $error->result;
}

subtest 'a lookup without is_vpn raises, and is_vpn reads as absent in its result' => sub {
    ($body, my $count) = ($basics, $origin->count);
    my $answer = eval { $client->lookup('9.9.9.9') };
    my $result = basics_of($@);
    ok(!defined $answer, 'no answer is returned');
    ok($result, 'the error carries the basics') or return diag($@);

    is($origin->count, $count + 1, 'in one request');
    is($result->is_vpn, undef, 'is_vpn reads as undef');
    is($result->has('is_vpn'), 0, 'and has says the answer left it out');
    ok(!exists $result->raw->{is_vpn}, 'with no key at all in the raw answer');
    is($result->cap_reached, 1, 'cap_reached says why');
    ok((!grep { $_ eq 'is_vpn' } $result->fields), 'and fields does not list it');
    is($result->is_relay, 0, 'the rest of the answer reads');
};

subtest 'a cached answer without is_vpn raises again, without it' => sub {
    ($body, my $count) = ($basics, $origin->count);
    my $cached = VPNDetection->new(base_url => $origin->url, retries => 1);
    eval { $cached->lookup('9.9.9.8') };
    my $first = basics_of($@);
    eval { $cached->lookup('9.9.9.8') };
    my $second = basics_of($@);

    is($origin->count, $count + 1, 'the second lookup came from the cache');
    for my $result ($first, $second) {
        ok($result, 'it raised with the basics') or next;
        is($result->is_vpn, undef, 'is_vpn reads as undef');
        is($result->has('is_vpn'), 0, 'and is not among the fields served');
    }
};

subtest 'my_ip without is_vpn raises, and is_vpn reads as absent' => sub {
    $body = $basics;
    my $answer = eval { VPNDetection->new(base_url => $origin->url, retries => 1, api_key => 'k')->my_ip };
    my $result = basics_of($@);
    ok(!defined $answer, 'no answer is returned');
    ok($result, 'the error carries the basics') or return diag($@);
    is($result->is_vpn, undef, 'is_vpn reads as undef');
    ok(!exists $result->raw->{is_vpn}, 'with no key at all');
};

subtest 'a batch entry without is_vpn is an error carrying it, the rest answers' => sub {
    my %entry = (
        '9.9.9.1' => { %$basics, ip => '9.9.9.1' },
        '9.9.9.2' => { %$full, ip => '9.9.9.2' },
    );
    $body = { results => \%entry, errors => {} };
    my $answers = VPNDetection->new(base_url => $origin->url, retries => 1, cache_size => 0)
        ->lookup_batch([sort keys %entry]);

    isa_ok($answers->{'9.9.9.1'}, 'VPNDetection::Error', 'the entry without is_vpn');
    my $result = basics_of($answers->{'9.9.9.1'});
    ok($result, 'carrying the basics') or return;
    is($result->is_vpn, undef, 'reads it as undef');
    is($result->has('is_vpn'), 0, 'and has says it was left out');
    isa_ok($answers->{'9.9.9.2'}, 'VPNDetection::Result', 'the entry with one');
    is($answers->{'9.9.9.2'}->is_vpn, 1, 'reads it as served');
};

subtest 'an is_vpn that is served reads as served' => sub {
    $body = $full;
    my $result = eval { $client->lookup('9.9.9.7') };
    ok($result, 'the answer is read') or return diag($@);
    is($result->is_vpn, 1, 'a served true');
    is($result->has('is_vpn'), 1, 'is among the fields');

    $body = { %$full, ip => '9.9.9.6', is_vpn => \0 };
    $result = eval { $client->lookup('9.9.9.6') };
    ok($result, 'a served false is read') or return diag($@);
    is($result->is_vpn, 0, 'as false');
    is($result->has('is_vpn'), 1, 'and is among the fields');
};

subtest 'an is_vpn that is null or of the wrong type is a retried server_error' => sub {
    my %cases = (
        'a null' => undef,
        'a string' => 'true',
        'a number' => 1,
        'a list' => [],
        'an object' => {},
    );
    for my $name (sort keys %cases) {
        $body = { %$full, is_vpn => $cases{$name} };
        my $count = $origin->count;
        my $fresh = VPNDetection->new(base_url => $origin->url, retries => 1, cache_size => 0);
        my $answer = eval { $fresh->lookup('9.9.9.5') };
        my $error = $@;

        ok(!defined $answer, "$name: no answer");
        is(ref $error && $error->kind, 'server_error', "$name: a server_error");
        is(ref $error && $error->status, 200, "$name: carrying the status");
        is($origin->count, $count + 2, "$name: retried");
    }
};

subtest 'a keyless lookup or batch past the address quota is sent once, with the API\'s words' => sub {
    my $words = 'this address\'s quota without an API key is used until it resets; a free key answers on: '
        . 'https://app.vpndetection.io/auth/signup?utm_source=api&utm_medium=referral&utm_campaign=keyless-limit';
    my $spent = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => { error => $words }, status => 429) });
    my $keyless = VPNDetection->new(base_url => $spent->url, retries => 2, cache_size => 0);

    my $answer = eval { $keyless->lookup('9.9.9.4') };
    my $error = $@;
    ok(!defined $answer, 'the lookup fails');
    is(ref $error && $error->kind, 'quota_exceeded', 'as quota_exceeded');
    is(ref $error && $error->retryable, 0, 'which is not retryable');
    is(ref $error && $error->message, $words, 'with the API\'s message');
    is(ref $error && $error->status, 429, 'and its status');
    is($spent->count, 1, 'sent once, whatever the retries');

    $spent->reset;
    my $answers = $keyless->lookup_batch(['9.9.9.3']);
    my $entry = $answers->{'9.9.9.3'};
    isa_ok($entry, 'VPNDetection::Error', 'the batch entry');
    is(ref $entry && $entry->kind, 'quota_exceeded', 'a quota_exceeded');
    is(ref $entry && $entry->message, $words, 'with the API\'s message');
    is($spent->count, 1, 'the batch was sent once, whatever the retries');
};

done_testing();
