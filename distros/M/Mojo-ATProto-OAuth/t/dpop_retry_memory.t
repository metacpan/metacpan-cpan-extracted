use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

use Mojo::ATProto::OAuth       qw//;
use Mojo::ATProto::OAuth::DPoP qw//;
use Mojo::JSON                 qw//;
use Mojo::Promise              qw//;
use Mojo::Transaction::HTTP    qw//;
use Scalar::Util               qw/weaken/;

# _post_dpop_retry_p must let go of everything it closed over once its
# promise has settled: the request body holds an authorization code or
# refresh token, and the key is the DPoP private key. The user agent is
# a fake that never touches the network.

use constant ROUNDS => 10;

my %destroyed;

package CountedBody {
    sub new($class)    { return bless({grant_type => 'fake', code => 'fake-code'}, $class) }
    sub DESTROY($self) { $destroyed{body}++ }
}

package CountedOAuth {
    use Mojo::Base 'Mojo::ATProto::OAuth', -signatures;
    sub DESTROY($self) { $destroyed{oauth}++ }
}

# Answers each post_p with the next scripted reply, on a later tick of
# the event loop. A reply is [status, json, nonce], or a plain string to
# reject with. Counts requests in the caller's scalar, and keeps nothing
# it was passed.
package FakeUA {
    use Mojo::Base -base, -signatures;
    has 'replies' => sub { [] };
    has 'count'   => undef;

    sub post_p($self, @) {
        ${$self->count}++;
        my $reply = shift(@{$self->replies}) // 'unexpected extra request';
        return Mojo::Promise->timer(0.01)->then(sub {
            die $reply, "\n" unless ref($reply);
            my ($status, $json, $nonce) = @$reply;
            my $tx = Mojo::Transaction::HTTP->new;
            $tx->res->code($status);
            $tx->res->headers->header('DPoP-Nonce' => $nonce) if defined($nonce);
            $tx->res->body(Mojo::JSON::encode_json($json));
            return $tx;
        });
    }
}

package main;

my $NONCE_REPLY = [400, {error => 'use_dpop_nonce'}, 'fake-nonce-1'];

sub fake_oauth($replies, $count) {
    return CountedOAuth->new(
        client_id    => 'https://client.example.com/oauth/client-metadata.json',
        callback_url => 'https://client.example.com/oauth/callback',
        ua           => FakeUA->new(replies => [@$replies], count => $count),
    );
}

# Starts a request in its own scope, so that the promise it returns is
# the only reference left to anything involved. $key_ref receives a weak
# reference to the DPoP key.
sub start_request($replies, $count, $key_ref) {
    my $key = Mojo::ATProto::OAuth::DPoP->generate_keypair;
    weaken($$key_ref = $key);
    return fake_oauth($replies, $count)->_post_dpop_retry_p(
        url   => 'https://auth.example.com/token',
        body  => CountedBody->new,
        key   => $key,
        label => 'fake request',
    );
}

# Waits for $promise without keeping a reference to it.
sub settle($promise) {
    my ($res, $nonce, $err);
    $promise->then(sub { ($res, $nonce) = @_; return }, sub { ($err) = @_; return })->wait;
    return ($res, $nonce, $err);
}

my @cases = (
    {
        name     => 'success at once',
        replies  => [[200, {ok => 1}, 'fake-nonce-1']],
        requests => 1,
        status   => 200,
        nonce    => 'fake-nonce-1',
    },
    {
        name     => 'success after a use_dpop_nonce retry',
        replies  => [$NONCE_REPLY, [200, {ok => 1}, 'fake-nonce-2']],
        requests => 2,
        status   => 200,
        nonce    => 'fake-nonce-2',
    },
    {
        name     => 'use_dpop_nonce twice stops after two attempts',
        replies  => [$NONCE_REPLY, [400, {error => 'use_dpop_nonce'}, 'fake-nonce-2']],
        requests => 2,
        status   => 400,
        nonce    => 'fake-nonce-2',
    },
    {
        name     => '400 with another error and a nonce',
        replies  => [[400, {error => 'invalid_request'}, 'fake-nonce-1']],
        requests => 1,
        error    => "fake request failed (HTTP 400): invalid_request\n",
    },
    {
        name     => '400 with another error and no nonce',
        replies  => [[400, {error => 'invalid_request'}]],
        requests => 1,
        status   => 400,
        nonce    => '',
    },
    {
        name     => 'connection error',
        replies  => ['Connection refused'],
        requests => 1,
        error    => "Connection refused\n",
    },
    {
        name     => 'connection error on the retry',
        replies  => [$NONCE_REPLY, 'Connection refused'],
        requests => 2,
        error    => "Connection refused\n",
    },
);

for my $case (@cases) {
    subtest $case->{name} => sub {
        %destroyed = (body => 0, oauth => 0);
        my ($count, $live_keys) = (0, 0);
        for my $round (1 .. ROUNDS) {
            my $key;
            my ($res, $nonce, $err) = settle(start_request($case->{replies}, \$count, \$key));
            $live_keys++ if defined($key);
            next if $round > 1;
            is($err, $case->{error}, 'expected error, or none');
            is(defined($res) ? $res->code : undef, $case->{status}, 'expected response status');
            is($nonce, $case->{nonce}, 'expected final nonce');
            is($count, $case->{requests}, 'expected number of requests');
        }
        is($destroyed{body}, ROUNDS, 'every request body was freed');
        is($destroyed{oauth}, ROUNDS, 'every client was freed');
        is($live_keys, 0, 'every DPoP key was freed');
    };
}

subtest 'the retry works when only the promise is kept and replies arrive later' => sub {
    %destroyed = (body => 0, oauth => 0);
    my ($count, $key) = (0);
    my $promise = start_request([$NONCE_REPLY, [200, {ok => 1}, 'fake-nonce-2']], \$count, \$key);

    is($count, 1, 'first request sent, reply still pending');
    is($destroyed{body}, 0, 'the body is alive while the request is under way');

    my ($res, $nonce, $err) = settle($promise);
    is($err, undef, 'no error');
    is($res->code, 200, 'the retried request succeeded');
    is($nonce, 'fake-nonce-2', 'the last nonce was returned');
    is($count, 2, 'retried once');
    is($destroyed{body}, 1, 'the body is freed once settled, even with the promise still held');
    is($destroyed{oauth}, 1, 'so is the client');
};

subtest 'the public callers free the client too' => sub {
    my $pem     = Mojo::ATProto::OAuth::DPoP->export_private_pem(Mojo::ATProto::OAuth::DPoP->generate_keypair);
    my $token   = [200, {sub => 'did:plc:fake', scope => 'atproto', access_token => 'fake-access', refresh_token => 'fake-refresh-2'}];
    my %callers = (
        send_auth_request_p => {
            reply => [201, {request_uri => 'urn:fake'}],
            start => sub($oauth) {
                return $oauth->send_auth_request_p({
                    issuer                                => 'https://auth.example.com',
                    token_endpoint                        => 'https://auth.example.com/token',
                    pushed_authorization_request_endpoint => 'https://auth.example.com/par',
                });
            },
        },
        send_initial_token_request_p => {
            reply => $token,
            start => sub($oauth) {
                return $oauth->send_initial_token_request_p('fake-code', {
                    state                      => 'fake-state',
                    pkce_verifier              => 'fake-verifier',
                    auth_server_url            => 'https://auth.example.com',
                    auth_server_token_endpoint => 'https://auth.example.com/token',
                    dpop_private_key_pem       => $pem,
                });
            },
        },
        refresh_tokens_p => {
            reply => $token,
            start => sub($oauth) {
                my $session = {
                    account_did                => 'did:plc:fake',
                    session_id                 => 'fake-session',
                    refresh_token              => 'fake-refresh-1',
                    auth_server_url            => 'https://auth.example.com',
                    auth_server_token_endpoint => 'https://auth.example.com/token',
                    dpop_private_key_pem       => $pem,
                };
                $oauth->store('Memory')->store->save_session($session);
                return $oauth->refresh_tokens_p($session);
            },
        },
    );

    for my $name (sort(keys(%callers))) {
        %destroyed = (body => 0, oauth => 0);
        my $count = 0;
        my ($result, undef, $err) = settle($callers{$name}->{start}->(fake_oauth([$NONCE_REPLY, $callers{$name}->{reply}], \$count)));
        is($err, undef, $name . ' succeeded');
        ok(defined($result), $name . ' returned a result');
        is($count, 2, $name . ' retried with the nonce');
        # Memory's per-session lock is released on a later tick than the result.
        Mojo::Promise->timer(0.01)->wait;
        is($destroyed{oauth}, 1, $name . ' freed the client');
    }
};

done_testing;
