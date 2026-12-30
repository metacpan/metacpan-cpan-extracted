use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(encode_json false true);
use Mojo::Promise;
use Scalar::Util qw(refaddr);
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# An answer holds hashes and lists, so an edit of the cache's own would reach every later
# caller of the address. Each call gets a copy of its own.

my $BODY = InternetDataTest::lookup_case('paid-every-detail')->{body};
my $CAPPED = '9.9.9.8';

sub body_for {
    my ($ip) = @_;
    return { %$BODY, ip => $ip, cap_reached => $ip eq $CAPPED ? true : false };
}

my $origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    if ($c->req->method eq 'POST') {
        my %results = map { ($_ => body_for($_)) } @{ $c->req->json->{ips} };
        return $c->render(json => { results => \%results, errors => {} });
    }
    $c->render(json => body_for($c->req->url->path->parts->[-1]));
});

sub client {
    return InternetData->new(base_url => $origin->url, api_key => 'k', retries => 0);
}

# What a caller may do to an answer it holds: a member, a nested hash, a list, the raw body.
sub edit {
    my ($answer) = @_;
    $answer->{is_vpn} = 'edited';
    $answer->location->{city} = 'edited';
    delete $answer->asn->{name};
    push @{ $answer->reverse_ip->{domains} }, 'edited';
    $answer->web->[0]{title} = 'edited';
    push @{ $answer->pubproxy->{protocols} }, 'edited';
    $answer->raw->{hostname} = 'edited';
    $answer->raw->{company}{name} = 'edited';
    return;
}

# The answer as it was served, read back through the result and through raw.
sub as_served {
    my ($answer, $ip, $label) = @_;
    my $want = body_for($ip);
    isa_ok($answer, 'InternetData::Result', $label) or return;
    my %read = map { ($_ => $answer->$_) } qw(location asn reverse_ip web pubproxy company);
    is_deeply(\%read, { map { ($_ => $want->{$_}) } keys %read }, "$label: the members as served");
    is($answer->is_vpn, 1, "$label: the flag as served");
    is(encode_json($answer->raw), encode_json($want), "$label: raw as served, byte for byte");
}

subtest 'a lookup, the one that fetched it and each cache hit after it' => sub {
    my $client = client();
    $origin->reset;
    my $first = $client->lookup('9.9.9.9');
    as_served($first, '9.9.9.9', 'the first answer');
    edit($first);
    my $second = $client->lookup('9.9.9.9');
    as_served($second, '9.9.9.9', 'a cache hit after an edit of the first');
    edit($second);
    as_served($client->lookup('9.9.9.9'), '9.9.9.9', 'one after an edit of a hit');
    is($origin->count, 1, 'all from one request');
};

subtest 'lookups sharing one request' => sub {
    my $client = client();
    $origin->reset;
    my ($led, $joined);
    Mojo::Promise->all(
        $client->lookup_p('9.9.9.9')->then(sub { $led = shift; edit($led) }),
        $client->lookup_p('9.9.9.9')->then(sub { $joined = shift }),
    )->wait;
    is($origin->count, 1, 'one request');
    isnt(refaddr($joined), refaddr($led), 'two answers');
    as_served($joined, '9.9.9.9', 'the joined one, after an edit of the other');
};

subtest 'a batch: what it fetched, what it cached and what it joined' => sub {
    my $client = client();
    $origin->reset;
    my $fetched = $client->lookup_batch(['9.9.9.9']);
    edit($fetched->{'9.9.9.9'});
    as_served($client->lookup('9.9.9.9'), '9.9.9.9', 'a lookup after an edit of what a batch fetched');
    my $cached = $client->lookup_batch(['9.9.9.9']);
    as_served($cached->{'9.9.9.9'}, '9.9.9.9', 'a batch after that edit');
    edit($cached->{'9.9.9.9'});
    as_served($client->lookup('9.9.9.9'), '9.9.9.9', 'a lookup after an edit of a cached batch answer');
    is($origin->count, 1, 'all from one request');

    $origin->reset;
    my ($led, $joined);
    Mojo::Promise->all(
        $client->lookup_p('1.1.1.1')->then(sub { $led = shift; edit($led) }),
        $client->lookup_batch_p(['1.1.1.1'])->then(sub { $joined = shift->{'1.1.1.1'} }),
    )->wait;
    is($origin->count, 1, 'a batch joins a lookup under way');
    as_served($joined, '1.1.1.1', 'and its answer is its own');
};

subtest 'the answer a capped call dies with' => sub {
    my $client = client();
    $origin->reset;
    my $died = sub {
        my $answer = eval { $client->lookup($CAPPED) };
        return ref $@ && $@->result;
    };
    my $first = $died->();
    edit($first);
    as_served($died->(), $CAPPED, 'the next error');
    my $batched = $client->lookup_batch([$CAPPED])->{$CAPPED};
    edit($batched->result);
    as_served($died->(), $CAPPED, 'the error after an edit of a batch one');
    is($origin->count, 1, 'all from one request');
};

# A program may forbid Storable to bless what it reads; the copy stays an answer.
subtest 'whatever Storable is told elsewhere' => sub {
    require Storable;
    my $client = client();
    $client->lookup('9.9.9.9');
    local $Storable::flags = 0;
    local $Storable::canonical = 1;
    as_served(scalar eval { $client->lookup('9.9.9.9') }, '9.9.9.9', 'with blessing forbidden');
};

done_testing();
