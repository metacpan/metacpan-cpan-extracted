use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(false true);
use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# 4.0.0 drops two members. `trial_expired` is no longer on any answer, so the
# result has no reader for it and `has` refuses it as it refuses any name that is
# not a field. `vpn.method` was never returned since 2026-10-20 and is no longer
# modeled, so an answer carrying one is read, whatever it holds, as it reads any
# member it does not know.

my $body;
my $origin = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => $body) });
my $client = VPNDetection->new(base_url => $origin->url, retries => 1, cache_size => 0);

subtest 'trial_expired is no member of an answer' => sub {
    $body = { ip => '9.9.9.1', is_vpn => false, cap_reached => false };
    my $result = $client->lookup('9.9.9.1');

    ok(!VPNDetection::Result->can('trial_expired'), 'a result has no trial_expired reader');
    eval { $result->has('trial_expired') };
    like($@, qr/unknown field 'trial_expired'/, 'has refuses it as it refuses any name that is not a field');
    ok((!grep { $_ eq 'trial_expired' } $result->fields), 'and fields never lists it');
    ok((!grep { $_ eq 'trial_expired' } @VPNDetection::Result::MARKERS), 'nor is it a marker');
};

subtest 'a trial_expired some other server sent is not read, and raises nothing' => sub {
    $body = { ip => '9.9.9.2', is_vpn => false, trial_expired => true };
    my $result = eval { $client->lookup('9.9.9.2') };
    ok($result, 'the answer is read') or return diag($@);
    ok(!exists $result->{trial_expired}, 'with no trial_expired among its members');
    is($result->is_vpn, 0, 'and is_vpn as served');
};

subtest 'vpn.method is not modeled, so an answer carrying one is read as given' => sub {
    for my $method ('scan', 5, [], {}) {
        $body = {
            ip => '9.9.9.3', is_vpn => true,
            vpn => { provider => 'mullvad', provider_name => 'Mullvad', last_seen => '2026-09-02', confidence => 'high',
                method => $method },
        };
        $origin->reset;
        my $result = eval { $client->lookup('9.9.9.3') };
        ok($result, 'read with a method of ' . (ref $method || $method)) or do { diag($@); next };
        is($result->vpn->{provider}, 'mullvad', 'the detail reads');
        is($origin->count, 1, 'in one request, never retried as an unreadable answer');
    }
};

subtest 'the detail a vpn answer is served with is every member read' => sub {
    $body = {
        ip => '9.9.9.4', is_vpn => true,
        vpn => { provider => 'mullvad', provider_name => 'Mullvad', last_seen => '2026-09-02', confidence => 'high' },
    };
    my $result = $client->lookup('9.9.9.4');
    is_deeply([sort keys %{ $result->vpn }], [qw(confidence last_seen provider provider_name)], 'the four members');
};

done_testing();
