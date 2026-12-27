use strict;
use warnings;

use lib 't/lib';

use Data::Dumper ();
use Mojo::Promise;
use Mojo::Util ();
use Storable ();
use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# What an app prints when it dumps the client, or an object made from it, holds
# neither the API key nor a user and password written into the base URL.

my $KEY = 'mslm_ZzTopSecretKey';
my $PASSWORD = 'Hunter2Password';

my @authorizations;
my $hold;
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    push @authorizations, $c->req->headers->authorization // '';
    return $c->render(json => VPNDetectionTest::Origin::batch_body($c, 0)) if $c->req->method eq 'POST';
    my $body = { ip => $c->req->url->path->parts->[-1] // '9.9.9.9', is_vpn => \0 };
    return VPNDetectionTest::Origin::slow_json($c, $body, $hold) if $hold;
    $c->render(json => $body);
});
(my $with_login = $origin->url) =~ s{\Ahttp://}{http://someone:$PASSWORD\@};

# Every way of writing a value out that a logger or an error page takes.
sub printed {
    my ($value) = @_;
    my $plain = do { local $Data::Dumper::Sortkeys = 1; Data::Dumper::Dumper($value) };
    my $source = do { local $Data::Dumper::Deparse = 1; Data::Dumper::Dumper($value) };
    return join "\n", $plain, $source, Mojo::Util::dumper($value);
}

sub hides {
    my ($value, $name) = @_;
    my $text = printed($value);
    my @shown = grep { index($text, $_) >= 0 } $KEY, $PASSWORD,
        Mojo::Util::b64_encode("someone:$PASSWORD", '');
    is_deeply(\@shown, [], "$name holds no key and no password");
}

subtest 'a client and what is made from it' => sub {
    for my $case ([keyed => api_key => $KEY], ['with no key']) {
        my ($name, %args) = @$case;
        my $client = VPNDetection->new(base_url => $with_login, retries => 0, %args);
        hides($client, "a fresh client, $name");
        @authorizations = ();
        $client->lookup('9.9.9.9');
        $client->lookup_batch(['9.9.9.10']);
        eval { $client->my_ip };
        like($authorizations[0], $args{api_key} ? qr/\ABearer \Q$KEY\E\z/ : qr/\ABasic /,
            "$name: the request still carries its credential");
        hides($client, "a client that has asked, $name");
        hides($client->database, "its database, $name");
        hides($client->oauth, "its oauth, $name");
        unlike($client->oauth->authorization_url('c', 'http://127.0.0.1/cb', 'x'), qr/\Q$PASSWORD\E|someone/,
            "$name: the link for a browser holds no login");
    }
};

subtest 'while a request is under way' => sub {
    my $client = VPNDetection->new(base_url => $with_login, api_key => $KEY, retries => 0);
    $hold = 0.3;
    my $during;
    @authorizations = ();
    my $lookup = $client->lookup_p('9.9.9.8');
    Mojo::Promise->timer(0.1)->then(sub { $during = printed($client) })->wait;
    $lookup->wait;
    $hold = undef;
    is(scalar @authorizations, 1, 'the request was under way when the client was printed');
    ok(defined $during && index($during, $KEY) < 0, 'and the print holds no key');
    ok(defined $during && index($during, $PASSWORD) < 0, 'and no password');
};

subtest 'a copy of a client still works' => sub {
    my $client = VPNDetection->new(base_url => $with_login, api_key => $KEY, retries => 0);
    my $copy = eval { Storable::dclone($client) };
    ok($copy, 'Storable copies a client that has not asked yet') or return diag("$@");
    hides($copy, 'the copy');
    @authorizations = ();
    is(eval { $copy->lookup('9.9.9.7')->ip }, '9.9.9.7', 'and the copy asks');
    is($authorizations[0], "Bearer $KEY", 'with the key');
};

done_testing();
