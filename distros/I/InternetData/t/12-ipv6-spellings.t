use strict;
use warnings;

use lib 't/lib';

use Mojo::Promise;
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# One IPv6 address has many spellings, and the API answers `ip` in one of them
# whichever it was asked about. A client that keyed its cache and its in-flight
# requests on the text it was handed asked again for each spelling.

my $groups = InternetDataTest::corpus()->{ipv6Spellings};
ok(@$groups >= 3, 'the corpus carries groups of spellings');

# What each spelling is answered as: the canonical text, as the API writes it.
my %answered = map { my $g = $_; (map { ($_ => $g->{carries}) } $g->{carries}, @{ $g->{ips} }) } @$groups;
my %rfc5952 = (
    '2606:4700:0:1:1:1:1:1' => '2606:4700:0:1:1:1:1:1',
    '2606:4700:0:0:1:0:0:0' => '2606:4700:0:0:1::',
    '2606:4700:0:0:1:0:0:1' => '2606:4700::1:0:0:1',
    '2606:4700:0:0:0:0:0:0' => '2606:4700::',
    '2A00:1450:0:0:0:0:0:1' => '2a00:1450::1',
);
%answered = (%answered, %rfc5952, map { ($_ => $_) } (values(%rfc5952), '8.8.8.8'));

my $googlebot = 'Googlebot/2.1 (+http://www.google.com/bot.html)';
my (@batches, $hold);
my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    if ($path eq '/batch') {
        my $json = $c->req->json;
        push @batches, $json;
        my %results = map { ($_ => InternetDataTest::lookup(ip => $answered{$_} // $_)) } @{ $json->{ips} };
        return InternetDataTest::Origin::slow_json($c, { results => \%results, errors => {} }, $hold);
    }
    (my $ip = $path) =~ s{^/}{};
    return $c->render(json => { error => 'not a valid IP address' }, status => 400)
        unless exists $answered{$ip};
    InternetDataTest::Origin::slow_json($c, InternetDataTest::lookup(ip => $answered{$ip}), $hold);
});

sub client { return InternetData->new(base_url => $origin->url, retries => 0, @_) }

sub fresh {
    $origin->reset;
    @batches = ();
    $hold = 0.001;
}

subtest 'every spelling looked up on one client is one request for the carried text' => sub {
    for my $group (@$groups) {
        my ($carries, $ips) = @$group{qw(carries ips)};
        fresh();
        my $client = client();
        for my $ip (@$ips) {
            is($client->lookup($ip)->ip, $carries, "$ip: answered as $carries");
        }
        is_deeply([$origin->paths], ["/$carries"], "$carries: " . @$ips . ' spellings sent one request');
    }
};

subtest 'spellings in flight together share one request' => sub {
    for my $group (@$groups) {
        my ($carries, $ips) = @$group{qw(carries ips)};
        fresh();
        $hold = 0.2;
        my $client = client();
        my @answers;
        Mojo::Promise->all(map { $client->lookup_p($_) } @$ips)->then(sub { @answers = map { $_->[0] } @_ })->wait;
        is_deeply([$origin->paths], ["/$carries"], "$carries: one request for every spelling at once");
        is_deeply([map { $_->ip } @answers], [($carries) x @$ips], "$carries: and every caller its answer");

        next unless @$ips > 1;
        fresh();
        $hold = 0.2;
        $client = client();
        my ($single, $batch);
        my ($first, @rest) = @$ips;
        Mojo::Promise->all(
            $client->lookup_p($first)->then(sub { $single = shift }),
            $client->lookup_batch_p(\@rest)->then(sub { $batch = shift }),
        )->wait;
        is_deeply([$origin->paths], ["/$carries"], "$carries: a batch of the other spellings joined the lookup");
        is_deeply([sort keys %$batch], [sort @rest], "$carries: and answered each as passed");
        is_deeply($batch->{$_}, $single, "$carries: $_ took the lookup's answer") for @rest;
    }
};

subtest 'a batch of spellings sends the address once and keys an answer under each as passed' => sub {
    for my $group (@$groups) {
        my ($carries, $ips) = @$group{qw(carries ips)};
        fresh();
        my $answers = client(cache_size => 0)->lookup_batch($ips);
        is_deeply([sort keys %$answers], [sort @$ips], "$carries: a key for each spelling as passed");
        is($answers->{$_}->ip, $carries, "$carries: $_ answered as $carries") for @$ips;
        is_deeply([map { $_->{ips} } @batches], [[$carries]], "$carries: the batch sent it once");
    }
};

subtest 'a batch keys an agent by the text it sends the address as' => sub {
    for my $group (@$groups) {
        my ($carries, $ips) = @$group{qw(carries ips)};
        fresh();
        client(cache_size => 0)->lookup_batch($ips, user_agents => { $ips->[-1] => $googlebot });
        is_deeply(
            \@batches,
            [{ ips => [$carries], user_agents => { $carries => $googlebot } }],
            "$carries: the agent of the last spelling is sent under the carried text",
        );
    }
};

subtest 'a batch is served from what another spelling left in the cache' => sub {
    for my $group (@$groups) {
        my ($carries, $ips) = @$group{qw(carries ips)};
        fresh();
        my $client = client();
        $client->lookup($ips->[0]);
        my $answers = $client->lookup_batch([@$ips[1 .. $#$ips]]);
        is($answers->{$_}->ip, $carries, "$carries: $_ answered from the cache") for @$ips[1 .. $#$ips];
        is_deeply([$origin->paths], ["/$carries"], "$carries: nothing sent past the lookup");
    }
};

subtest 'an address is sent as RFC 5952 writes it' => sub {
    for my $given (sort keys %rfc5952) {
        fresh();
        client()->lookup($given);
        is_deeply([$origin->paths], ["/$rfc5952{$given}"], "$given: sent as $rfc5952{$given}");
    }
};

subtest 'a bogon keeps the text it was asked about, and nothing is sent' => sub {
    fresh();
    my $client = client();
    for my $ip ('FD00:0:0:0:0:0:0:1', 'fd00::1', 'fe80:0000:0000:0000:0000:0000:0000:0001') {
        my $result = $client->lookup($ip);
        is($result->is_bogon, 1, "$ip: a bogon");
        is($result->ip, $ip, "$ip: answered as asked");
    }
    my $answers = $client->lookup_batch(['FD00:0:0:0:0:0:0:1', 'fd00::1']);
    is($answers->{'FD00:0:0:0:0:0:0:1'}->ip, 'FD00:0:0:0:0:0:0:1', 'a batch answers each as asked');
    is($answers->{'fd00::1'}->ip, 'fd00::1', 'and the other too');
    is($origin->count, 0, 'with no request');
};

subtest 'an IPv4 address and a string that is no address are never rewritten' => sub {
    fresh();
    my $client = client();
    $client->lookup('8.8.8.8');
    my $error = eval { $client->lookup('2606:4700:4700::GGGG'); 0 } || $@;
    is(ref $error && $error->kind, 'bad_request', 'a string that is no address is refused before it is sent');
    is_deeply([$origin->paths], ['/8.8.8.8'], 'and only the address was sent');

    $client->lookup_batch(['2606:4700:4700::GGGG']);
    is_deeply([map { $_->{ips} } @batches], [['2606:4700:4700::GGGG']], 'a batch sends it as given');
};

done_testing;
