use strict;
use warnings;

use lib 't/lib';

use Mojo::UserAgent;
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# A lone surrogate has no UTF-8 form, and Cpanel::JSON::XS, which Mojo::JSON uses when it
# is installed, dies writing one. A batch writes what a single lookup sends in its place,
# U+FFFD, and a batch whose request cannot be written leaves no address waited on.

my @posted;
my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    if ($c->req->method eq 'GET') {
        return $c->render(json => InternetDataTest::lookup(ip => $c->req->url->path->parts->[-1]));
    }
    push @posted, $c->req->json;
    my (%results, %errors);
    for my $ip (@{ $posted[-1]{ips} }) {
        if ($ip =~ /\A[0-9.]+\z|:/) { $results{$ip} = InternetDataTest::lookup(ip => $ip) }
        else { $errors{$ip} = { status => 400, error => 'not an address' } }
    }
    $c->render(json => { results => \%results, errors => \%errors });
});

my $LINE = "not\x{d800}an address";
# The zone names an interface, so this is an address, and one a lookup waits for.
my $ZONED = "2606:4700::1111%\x{d800}";
my $AGENT = "Mozilla/5.0 \x{d800}";

# A cache that keeps nothing, so a later lookup asks again, and still shares a request.
sub client {
    return InternetData->new(base_url => $origin->url, api_key => 'k', retries => 0, cache_ttl => 0, @_);
}

# What a promise settles with, or the string below where it never does.
sub settled {
    my ($promise) = @_;
    my $got;
    $promise->timeout(5 => 'never answered')->then(sub { $got = shift }, sub { $got = shift })->wait;
    return $got;
}

my @forms = (
    ['lookup_batch' => sub { my $client = shift; return $client->lookup_batch(@_) }],
    ['lookup_batch_p' => sub { my $client = shift; return settled($client->lookup_batch_p(@_)) }],
);

sub asks_again {
    my ($client, $name, @ips) = @_;
    my $at = 0;
    for my $ip (@ips) {
        $at++;
        is(ref settled($client->lookup_p($ip)), 'InternetData::Result', "$name: a later lookup of address $at asks");
    }
}

subtest 'a line holding one fails no address sent with it' => sub {
    for my $form (@forms) {
        my ($name, $batch) = @$form;
        my $client = client();
        @posted = ();
        my $answers = eval { $batch->($client, [$LINE, $ZONED, '9.9.9.9']) };
        is($@, '', "$name: the batch does not die");
        is(ref $answers->{'9.9.9.9'}, 'InternetData::Result', "$name: the address beside it is answered");
        is(ref $answers->{$ZONED}, 'InternetData::Result', "$name: and one holding it in its zone");
        my $error = $answers->{$LINE};
        is($error && $error->status, 400, "$name: the line has the API's error, under its own text");
        is_deeply($posted[0] && $posted[0]{ips}, ["not\x{fffd}an address", "2606:4700::1111%\x{fffd}", '9.9.9.9'],
            "$name: written as U+FFFD");
        asks_again($client, $name, '9.9.9.9', $ZONED);
    }
};

subtest 'a user_agent holding one is sent as a lookup sends it' => sub {
    for my $form (@forms) {
        my ($name, $batch) = @$form;
        my $client = client();
        @posted = ();
        my $answers = eval {
            $batch->($client, ['9.9.9.9', '1.1.1.1'], user_agents => { '9.9.9.9' => $AGENT });
        };
        is($@, '', "$name: the batch does not die");
        is(ref $answers->{'9.9.9.9'}, 'InternetData::Result', "$name: the address with it is answered");
        is(ref $answers->{'1.1.1.1'}, 'InternetData::Result', "$name: and the other");
        is($posted[0] && $posted[0]{user_agents}{'9.9.9.9'}, "Mozilla/5.0 \x{fffd}", "$name: the agent sent");
        asks_again($client, $name, '9.9.9.9', '1.1.1.1');
    }
    $origin->reset;
    my $answer = settled(client()->lookup_p('9.9.9.9', user_agent => $AGENT));
    is(ref $answer, 'InternetData::Result', 'a single lookup is answered');
    my ($request) = $origin->requests;
    is($request && $request->{query}{user_agent}, "Mozilla/5.0 \x{fffd}", 'with the same agent');
    $origin->reset;
    $answer = settled(client()->my_ip_p(user_agent => $AGENT));
    is(ref $answer, 'InternetData::Result', 'my_ip is answered');
    ($request) = $origin->requests;
    is($request && $request->{query}{user_agent}, "Mozilla/5.0 \x{fffd}", 'with it too');
};

# Two addresses can be written as one text, so its answer is kept under neither.
subtest 'an answer to an address written as other text is not cached' => sub {
    my $client = client(cache_ttl => 3600);
    my $answers = eval { $client->lookup_batch([$ZONED, '9.9.9.9']) };
    is(ref $answers->{$ZONED}, 'InternetData::Result', 'the batch is answered');
    $origin->reset;
    is(ref settled($client->lookup_p('9.9.9.9')), 'InternetData::Result', 'an address written as asked');
    is($origin->count, 0, 'is cached');
    is(ref settled($client->lookup_p($ZONED)), 'InternetData::Result', 'one written otherwise');
    is($origin->count, 1, 'is asked again');
};

subtest 'a request that cannot be written is each address\'s error' => sub {
    for my $form (@forms) {
        my ($name, $batch) = @$form;
        my $ua = Mojo::UserAgent->new;
        $ua->transactor->add_generator(json => sub { die "the body could not be written\n" });
        my $client = client(ua => $ua);
        $origin->reset;
        my $answers = eval { $batch->($client, ['9.9.9.9', '1.1.1.1']) };
        is($@, '', "$name: the batch does not die");
        for my $ip ('9.9.9.9', '1.1.1.1') {
            my $error = $answers->{$ip};
            is($error && $error->kind, 'network', "$name: $ip has an error");
            is($error && $error->message, 'the body could not be written', "$name: saying why");
        }
        is($origin->count, 0, "$name: nothing was sent");
        asks_again($client, $name, '9.9.9.9', '1.1.1.1');
    }
};

done_testing();
