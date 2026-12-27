use strict;
use warnings;

use lib 't/lib';

use Mojo::JSON qw(false true);
use Mojo::Promise;
use Scalar::Util ();
use Test::More;
use Time::HiRes ();
use VPNDetection;
use VPNDetectionTest::Origin;

# An answer carrying `cap_reached: true` raises `quota_exceeded`, with the answer
# as the error's `result`: the call, the answer fresh or cached, my_ip with a key
# and every batch entry. It is never retried and no option turns it off. A bogon,
# an answer without the flag and one that says false never raise.

use constant MESSAGE => "the organization's quota is used up; this answer has the basics";

my $as = { asn => 9009, name => 'M247 Europe SRL', domain => 'm247global.com', prefix => '146.70.116.0/24',
    country => 'US', rpki_status => 'valid' };

sub basics {
    my ($ip) = @_;
    return { ip => $ip, is_relay => false, is_tor => false, is_anycast => false, asn => { %$as }, cap_reached => true };
}

sub full {
    my ($ip) = @_;
    return { ip => $ip, is_vpn => false, is_relay => false, is_tor => false, is_anycast => false,
        asn => { %$as, type => 'hosting' }, cap_reached => false };
}

my %served;
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    if ($path eq '/batch') {
        my @ips = @{ $c->req->json->{ips} };
        return $c->render(json => { results => { map { ($_ => $served{$_}->($_)) } @ips }, errors => {} });
    }
    return $c->render(json => $served{myip}->('9.9.9.9')) if $path eq '/myip';
    (my $ip = $path) =~ s{^/}{};
    $c->render(json => $served{$ip}->($ip));
});

sub client {
    return VPNDetection->new(base_url => $origin->url, retries => 3, @_);
}

# The value if it is one of the library's errors, else undef: a result or an empty
# `$@` is none, and a test that called a method on it would end the file.
sub error_of {
    return Scalar::Util::blessed($_[0]) && $_[0]->isa('VPNDetection::Error') ? $_[0] : undef;
}

# What a call raised, as the call's caller sees it.
sub raised {
    my ($call) = @_;
    my $answer = eval { $call->() };
    return ($answer, $@);
}

subtest 'a lookup past the quota raises quota_exceeded with the basics as its result' => sub {
    %served = ('9.9.9.1' => \&basics);
    $origin->reset;
    my ($answer, $error) = raised(sub { client()->lookup('9.9.9.1') });

    ok(!defined $answer, 'no answer is returned');
    isa_ok($error, 'VPNDetection::Error') or return;
    is($error->kind, 'quota_exceeded', 'it is quota_exceeded');
    is($error->retryable, 0, 'not retryable');
    is($error->status, 200, 'with the status the answer came with');
    is($error->message, MESSAGE, 'saying the answer has the basics');
    is("$error", MESSAGE, 'and stringifying to that');
    is($origin->count, 1, 'sent once, whatever the retries');

    my $result = $error->result;
    isa_ok($result, 'VPNDetection::Result', 'result') or return;
    is($result->ip, '9.9.9.1', 'the answer is the address asked for');
    is($result->cap_reached, 1, 'cap_reached is true');
    is($result->is_relay, 0, 'the basics read');
    is($result->asn->{asn}, 9009, 'with the AS');
    is($result->has('is_vpn'), 0, 'and is_vpn is not in the answer');
    is($result->is_vpn, undef, 'so it reads as undef, never false');
    ok(!exists $result->asn->{type}, 'and the AS has no type key');
    is($result->asn->{type}, undef, 'which reads as undef, never an empty string');
};

subtest 'an answer within the quota, with cap_reached false or absent, raises nothing' => sub {
    $origin->reset;
    my %cases = (
        'false' => sub { full($_[0]) },
        'absent' => sub { my $body = full($_[0]); delete $body->{cap_reached}; $body },
    );
    my $n = 0;
    for my $name (sort keys %cases) {
        my $ip = '9.9.8.' . ++$n;
        %served = ($ip => $cases{$name});
        my ($answer, $error) = raised(sub { client()->lookup($ip) });
        ok(defined $answer, "$name: the lookup answers") or diag($error);
        is($error, '', "$name: and raises nothing");
        is($answer && $answer->is_vpn, 0, "$name: reading the answer as served");
    }
};

# A null says nothing either way, so the answer is unreadable rather than capped or whole.
subtest 'a null cap_reached is an unreadable answer, never a capped one' => sub {
    %served = ('9.9.8.9' => sub { my $body = full($_[0]); $body->{cap_reached} = undef; $body });
    my ($answer, $error) = raised(sub { client(retries => 0)->lookup('9.9.8.9') });
    ok(!defined $answer, 'no answer');
    is(error_of($error) && $error->kind, 'server_error', 'a server_error');
};

subtest 'a bogon never raises and never reaches the network' => sub {
    %served = ();
    $origin->reset;
    my ($answer, $error) = raised(sub { client()->lookup('10.0.0.1') });
    ok(defined $answer, 'the bogon is answered');
    is($error, '', 'without raising');
    is($origin->count, 0, 'and without a request');
    my $entry = client()->lookup_batch(['10.0.0.1'])->{'10.0.0.1'};
    isa_ok($entry, 'VPNDetection::Result', 'a batch bogon');
};

subtest 'my_ip raises on a capped answer, and not on a keyless one' => sub {
    %served = (myip => \&basics);
    my ($answer, $error) = raised(sub { client(api_key => 'key')->my_ip });
    ok(!defined $answer, 'a keyed my_ip returns nothing');
    is(error_of($error) && $error->kind, 'quota_exceeded', 'it raises quota_exceeded');
    is(error_of($error) && $error->retryable, 0, 'not retryable');
    is(error_of($error) && $error->result && $error->result->ip, '9.9.9.9', 'carrying the answer');
    is(error_of($error) && $error->result && $error->result->has('is_vpn'), 0, 'with no is_vpn');

    my $keyless = sub { my $body = full($_[0]); delete $body->{cap_reached}; $body };
    %served = (myip => $keyless);
    ($answer, $error) = raised(sub { client()->my_ip });
    ok(defined $answer, 'a keyless my_ip answers') or diag($error);
    is($answer && $answer->ip, '9.9.9.9', 'for its address');
};

subtest 'a batch entry that is capped is that entry\'s error, and the rest answer' => sub {
    %served = ('9.9.7.1' => \&basics, '9.9.7.2' => \&full, '9.9.7.3' => \&basics);
    $origin->reset;
    my $answers = client()->lookup_batch(['9.9.7.1', '9.9.7.2', '9.9.7.3', '10.0.0.1']);

    is_deeply([sort keys %$answers], [qw(10.0.0.1 9.9.7.1 9.9.7.2 9.9.7.3)], 'the batch returns every address');
    for my $ip (qw(9.9.7.1 9.9.7.3)) {
        my $entry = $answers->{$ip};
        isa_ok($entry, 'VPNDetection::Error', "$ip") or next;
        is($entry->kind, 'quota_exceeded', "$ip: quota_exceeded");
        is($entry->retryable, 0, "$ip: not retryable");
        is($entry->status, 200, "$ip: status 200");
        is($entry->message, MESSAGE, "$ip: the message");
        is($entry->result && $entry->result->ip, $ip, "$ip: carries its own answer");
        is($entry->result && $entry->result->cap_reached, 1, "$ip: cap_reached is true");
    }
    isa_ok($answers->{'9.9.7.2'}, 'VPNDetection::Result', 'the entry within the quota');
    isa_ok($answers->{'10.0.0.1'}, 'VPNDetection::Result', 'the bogon');
    is($origin->count, 1, 'one request, nothing retried per entry');
};

subtest 'each hit on a capped answer raises again, with no request' => sub {
    %served = ('9.9.6.1' => \&basics);
    $origin->reset;
    my $client = client();

    for my $round (1 .. 3) {
        my ($answer, $error) = raised(sub { $client->lookup('9.9.6.1') });
        ok(!defined $answer, "round $round: no answer");
        is(error_of($error) && $error->kind, 'quota_exceeded', "round $round: quota_exceeded");
        is(error_of($error) && $error->result && $error->result->cap_reached, 1, "round $round: result");
    }
    is($origin->count, 1, 'three lookups cost one request');

    my $entry = $client->lookup_batch(['9.9.6.1'])->{'9.9.6.1'};
    isa_ok($entry, 'VPNDetection::Error', 'a batch entry served from the cache');
    is(error_of($entry) && $entry->kind, 'quota_exceeded', 'raises as well');
    is($origin->count, 1, 'with no request');

    my $left = $client->{cache}->expiry('9.9.6.1') - Time::HiRes::time();
    cmp_ok($left, '<=', 60, 'held for a minute at most under the default hour');
    cmp_ok($left, '>', 55, 'and not shorter');

    my $short = client(cache_ttl => 5);
    eval { $short->lookup('9.9.6.1') };
    cmp_ok($short->{cache}->expiry('9.9.6.1') - Time::HiRes::time(), '<=', 5, 'a shorter TTL still rules');
};

subtest 'a full answer keeps the configured TTL' => sub {
    %served = ('9.9.6.2' => \&full);
    my $client = client(cache_ttl => 3600);
    $client->lookup('9.9.6.2');
    cmp_ok($client->{cache}->expiry('9.9.6.2') - Time::HiRes::time(), '>', 3000, 'held for the TTL, not a minute');
};

subtest 'concurrent lookups of a capped address each raise, off one request' => sub {
    %served = ('9.9.5.1' => \&basics);
    $origin->reset;
    my $client = client();
    my @outcomes;
    my @promises = map {
        $client->lookup_p('9.9.5.1')->then(
            sub { push @outcomes, 'answered' },
            sub { push @outcomes, error_of($_[0]) && $_[0]->kind },
        )
    } 1 .. 5;
    Mojo::Promise->all(@promises)->wait;

    is_deeply(\@outcomes, [('quota_exceeded') x 5], 'every waiter raises');
    is($origin->count, 1, 'off one request');

    # A batch joining a lookup in flight takes its answer as that entry's error.
    $origin->reset;
    my $joined = client();
    my $lookup = $joined->lookup_p('9.9.5.1')->catch(sub { });
    my $batch = $joined->lookup_batch_p(['9.9.5.1']);
    my $entry;
    Mojo::Promise->all($lookup, $batch->then(sub { $entry = shift->{'9.9.5.1'} }))->wait;
    isa_ok($entry, 'VPNDetection::Error', 'a batch entry that joined the lookup');
    is(error_of($entry) && $entry->kind, 'quota_exceeded', 'raises as well');
    is($origin->count, 1, 'off one request');
};

subtest 'a lookup joining a batch in flight raises, and the error is not cached as an answer' => sub {
    %served = ('9.9.4.1' => \&basics);
    $origin->reset;
    my $client = client();
    my $batch = $client->lookup_batch_p(['9.9.4.1']);
    my ($outcome, $entry);
    my $lookup = $client->lookup_p('9.9.4.1')->then(sub { $outcome = 'answered' }, sub { $outcome = error_of($_[0]) && $_[0]->kind });
    Mojo::Promise->all($lookup, $batch->then(sub { $entry = shift->{'9.9.4.1'} }))->wait;

    is($outcome, 'quota_exceeded', 'the lookup that joined raises');
    isa_ok($entry, 'VPNDetection::Error', 'and the batch entry is the error');
    is($origin->count, 1, 'off one request');
    my $cached = $client->{cache}->get('9.9.4.1');
    isa_ok($cached, 'VPNDetection::Result', 'what the cache holds is the answer, so a hit can raise again');
};

subtest 'a cap_reached of the wrong type is a retried server_error, not a raise' => sub {
    for my $wrong ('true', 1, [], {}) {
        %served = ('9.9.3.1' => sub { my $body = basics($_[0]); $body->{cap_reached} = $wrong; $body });
        $origin->reset;
        my ($answer, $error) = raised(sub { client(retries => 1, cache_size => 0)->lookup('9.9.3.1') });
        ok(!defined $answer, 'no answer');
        is(error_of($error) && $error->kind, 'server_error', 'a server_error');
        is($origin->count, 2, 'retried once');
    }
};

subtest 'no client option turns the raise off' => sub {
    for my $option (qw(raise_on_cap quota_exceeded cap_reached throw_on_cap)) {
        eval { VPNDetection->new($option => 0) };
        like($@, qr/unknown option/, "$option is refused rather than ignored");
    }
};

subtest 'a quota_exceeded from a 429 carries no result' => sub {
    my $spent = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => { error => 'spent' }, status => 429) });
    my ($answer, $error) = raised(sub { VPNDetection->new(base_url => $spent->url, retries => 1)->lookup('9.9.2.1') });
    is(error_of($error) && $error->kind, 'quota_exceeded', 'a 429 without Retry-After');
    ok(error_of($error) && !defined $error->result, 'has no result');
    is(error_of($error) && $error->status, 429, 'and keeps its status');
};

done_testing();
