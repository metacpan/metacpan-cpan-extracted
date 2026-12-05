use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(false true);
use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# 4.1.0 reads ISP Proxy IP: `is_ispproxy`, and `ispproxy` with its provider, its
# name, the days it was first and last listed and a confidence. It is its own
# shape, with none of the other proxy details' hit counts. Like every paid member
# it is absent where a plan leaves it out, and `{}` where its flag is false.

my $body;
my $origin = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => $body) });
my $client = VPNDetection->new(base_url => $origin->url, retries => 0, cache_size => 0);

my %detail = (
    provider => 'brightdata', provider_name => 'Bright Data',
    first_seen => '2026-12-03', last_seen => '2026-12-04', confidence => 'high',
);

subtest 'a populated ISP proxy answer reads every member' => sub {
    $body = {
        ip => '9.9.9.1', is_vpn => false, is_mobproxy => false, is_ispproxy => true, is_pubproxy => false,
        mobproxy => {}, ispproxy => {%detail}, pubproxy => {},
    };
    my $result = $client->lookup('9.9.9.1');

    ok($result->has('is_ispproxy'), 'is_ispproxy was served');
    is($result->is_ispproxy, 1, 'and is true');
    ok($result->has('ispproxy'), 'ispproxy was served');
    is_deeply($result->ispproxy, {%detail}, 'with the detail as served');
    is_deeply($result->raw->{ispproxy}, {%detail}, 'and the raw body the same');

    my @fields = $result->fields;
    my %at = map { $fields[$_] => $_ } 0 .. $#fields;
    is($at{is_ispproxy}, $at{is_mobproxy} + 1, 'is_ispproxy follows is_mobproxy');
    is($at{ispproxy}, $at{mobproxy} + 1, 'ispproxy follows mobproxy');
};

subtest 'an unattributed address has an empty provider, which is read as served' => sub {
    $body = {
        ip => '9.9.9.2', is_vpn => false, is_ispproxy => true,
        ispproxy => { %detail, provider => '', provider_name => '', confidence => 'low' },
    };
    my $result = $client->lookup('9.9.9.2');
    is($result->ispproxy->{provider}, '', 'the provider is an empty string, not undef');
    is($result->ispproxy->{provider_name}, '', 'and so is its name');
    is($result->ispproxy->{confidence}, 'low', 'the confidence is as served');
};

subtest 'a false flag has an empty object, and a plan without the member has neither' => sub {
    $body = { ip => '9.9.9.3', is_vpn => false, is_ispproxy => false, ispproxy => {} };
    my $paid = $client->lookup('9.9.9.3');
    is($paid->is_ispproxy, 0, 'a served false is 0');
    ok($paid->has('ispproxy'), 'the detail was served');
    is_deeply($paid->ispproxy, {}, 'and is empty');

    $body = { ip => '9.9.9.4', is_vpn => false };
    my $free = $client->lookup('9.9.9.4');
    is($free->has('is_ispproxy'), 0, 'a plan without it does not carry the flag');
    is($free->is_ispproxy, undef, 'which reads as undef, never false');
    ok(!exists $free->{is_ispproxy}, 'with no key at all');
    is($free->has('ispproxy'), 0, 'nor the detail');
    is($free->ispproxy, undef, 'which reads as undef, never an empty object');
    ok(!exists $free->{ispproxy}, 'with no key at all');
};

subtest 'a confidence outside the three is handed back as served, never refused' => sub {
    for my $confidence ('certain', 'HIGH', '') {
        $body = { ip => '9.9.9.5', is_vpn => false, is_ispproxy => true, ispproxy => { %detail, confidence => $confidence } };
        $origin->reset;
        my $result = eval { $client->lookup('9.9.9.5') };
        ok($result, "a confidence of '$confidence' reads") or do { diag($@); next };
        is($result->ispproxy->{confidence}, $confidence, 'as served');
        is($origin->count, 1, 'and is never retried as an unreadable answer');
    }
};

subtest 'first_seen and last_seen are days that exist' => sub {
    for my $day ('2026-02-30', '2026-12-04T00:00:00Z', 'yesterday') {
        for my $member (qw(first_seen last_seen)) {
            $body = { ip => '9.9.9.6', is_vpn => false, is_ispproxy => true, ispproxy => { %detail, $member => $day } };
            $origin->reset;
            my $result = eval { $client->lookup('9.9.9.6') };
            my $error = $@;
            ok(!$result, "$member of '$day' is refused");
            is(ref $error && $error->kind, 'server_error', 'as an unreadable answer');
        }
    }
};

subtest 'a batch entry reads it the same way' => sub {
    $body = {
        results => { '9.9.9.7' => { ip => '9.9.9.7', is_vpn => false, is_ispproxy => true, ispproxy => {%detail} } },
        errors => {},
    };
    my $entry = $client->lookup_batch(['9.9.9.7'])->{'9.9.9.7'};
    isa_ok($entry, 'VPNDetection::Result') or return;
    is($entry->is_ispproxy, 1, 'is_ispproxy');
    is_deeply($entry->ispproxy, {%detail}, 'ispproxy');
};

subtest 'a bogon answers locally with both members, false and empty' => sub {
    $origin->reset;
    my $result = $client->lookup('10.0.0.1');
    is($origin->count, 0, 'without a request');
    ok($result->has('is_ispproxy'), 'is_ispproxy is present');
    is($result->is_ispproxy, 0, 'and false');
    ok($result->has('ispproxy'), 'ispproxy is present');
    is_deeply($result->ispproxy, {}, 'and empty');
};

done_testing();
