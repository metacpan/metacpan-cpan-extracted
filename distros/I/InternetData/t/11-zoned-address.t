use strict;
use warnings;

use lib 't/lib';

use Test::More;
use InternetData;
use InternetDataTest::Origin;

# A link-local peer arrives as `fe80::1%eth0`, a zone and all, and the API refuses a zone with a 400.

my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    return $c->render(json => InternetDataTest::Origin::batch_body($c, 0))
        if $c->req->url->path->to_string eq '/batch';
    $c->render(json => { error => 'not a valid IP address' }, status => 400);
});

subtest 'a zoned bogon is answered locally, under the text it was passed as' => sub {
    $origin->reset;
    my @zoned = ('fe80::1%eth0', '::1%lo', 'fe80::1%12', '::ffff:10.0.0.1%eth0');
    my $client = InternetData->new(base_url => $origin->url, retries => 0);
    for my $ip (@zoned) {
        # Evaluated, so one that reached the network fails here rather than ending the file.
        my $result = eval { $client->lookup($ip) };
        ok($result, "$ip: answered") or diag($@);
        next unless $result;
        is($result->is_bogon, 1, "$ip: a bogon");
        is($result->ip, $ip, "$ip: the zone stays in ip");
    }
    is($origin->count, 0, 'no lookup was sent');

    my $answers = $client->lookup_batch(\@zoned);
    is_deeply([sort keys %$answers], [sort @zoned], 'a batch keys each entry by the text passed');
    for my $ip (@zoned) {
        is($answers->{$ip}->ip, $ip, "$ip: and its entry carries it");
        is($answers->{$ip}->is_bogon, 1, "$ip: a bogon's entry");
    }
    is($origin->count, 0, 'no batch was sent');
};

subtest 'a zone does not change what is sent for an address that is no bogon' => sub {
    $origin->reset;
    my $client = InternetData->new(base_url => $origin->url, retries => 0);
    my @sent = ('2606:4700:4700::1111%eth0', '::ffff:8.8.8.8%eth0');
    for my $ip (@sent) {
        my $error = eval { $client->lookup($ip); 0 } || $@;
        is(ref $error && $error->kind, 'bad_request', "$ip: the API's to judge");
    }
    is_deeply([$origin->paths], [map { '/' . s/%/%25/gr } @sent], 'each sent as given, its zone escaped');
};

subtest 'a zone makes no address of what is none' => sub {
    $origin->reset;
    my $client = InternetData->new(base_url => $origin->url, retries => 0);
    for my $ip ('10.0.0.1%eth0', 'fe80::1%') {
        my $error = eval { $client->lookup($ip); 0 } || $@;
        is(ref $error && $error->kind, 'bad_request', "$ip: no address");
    }
    is($origin->count, 0, 'and nothing is sent');
};

done_testing;
