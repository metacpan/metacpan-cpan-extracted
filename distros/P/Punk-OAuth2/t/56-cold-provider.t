#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;
use POTest;
use POUA;
use MockIdP;

# Discovery is kept on the provider, and each worker has a provider of its
# own. So a login begun on one worker can come back to another that has
# never discovered anything: a second worker, or one started since. Two
# applications with one session secret stand in for the two workers here.
# Each has its own provider, and a cookie from one is read by the other.

my $idp_app = MockIdP::app();
my $ua = POUA->new(map => { idp_origin() => $idp_app });

my %provider_config = (
    preset        => 'oidc',
    issuer        => $MockIdP::ISSUER,
    discovery     => 1,
    client_id     => $MockIdP::CLIENT_ID,
    client_secret => $MockIdP::CLIENT_SECRET,
    scope         => 'openid email profile',
    allow_local   => 1,
    ua            => $ua,
    algs          => ['ES256'],
);

my (@logins, $last_tokens);
my %login_config = (
    on_login => sub {
        my ($c, $identity, $tokens) = @_;
        push @logins, $identity;
        $last_tokens = $tokens;
        return;
    },
    base_url    => POTest::client_origin(),
    redirect_ok => '/welcome',
);

{
    package WorkerOne;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'two-worker-secret', expires => '1h';
    plugin 'OAuth2';
    oauth2 idp => { %provider_config };
    oauth2_login '/auth' => { %login_config };
}
{
    package WorkerTwo;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'two-worker-secret', expires => '1h';
    plugin 'OAuth2';
    oauth2 idp => { %provider_config };
    oauth2_login '/auth' => { %login_config };
}
my $one = WorkerOne->to_app;
my $two = WorkerTwo->to_app;

sub discoveries {
    return scalar grep { $_->[1] =~ m{/\.well-known/openid-configuration\z} }
        @{ $ua->log };
}

# ---- begun on one worker, completed on another -------------------------------
{
    MockIdP::reset_state();
    my %jar;
    my ($status, $headers) = POTest::hit($one, GET => '/auth/idp',
                                         cookies => \%jar);
    is $status, 302, 'the login begins on the first worker';
    is discoveries(), 1, 'which discovered the endpoints for itself';

    (my $authorize = $headers->{location}) =~ s/\A\Q@{[idp_origin()]}\E//;
    ($status, $headers) = POTest::hit($idp_app, GET => $authorize);
    is $status, 302, 'the provider sends the browser back';
    (my $callback = $headers->{location})
        =~ s/\A\Q@{[POTest::client_origin()]}\E//;

    ($status, $headers) = POTest::hit($two, GET => $callback,
                                      cookies => \%jar);
    is_deeply [ login_log() ], [],
        'the callback on a worker that never began a login logs no failure';
    is $status, 302, 'and completes the login';
    is $headers->{location}, '/welcome', 'with the redirect a login ends in';
    is discoveries(), 2, 'having discovered the endpoints for itself';
    is scalar @logins, 1, 'on_login is called once';
    is $logins[0]{sub}, 'user-1',
        'with an identity verified against the key set discovery named';
}

# ---- a provider driven by hand, with no ensure_endpoints ---------------------
{
    my $cold = Punk::OAuth2::Provider->new(idp => %provider_config);
    my $fresh = eval { $cold->refresh(undef, $last_tokens) };
    ok $fresh && $fresh->access_token,
        'refresh on a provider that has discovered nothing discovers first'
        or diag $@;
}
{
    MockIdP::reset_state();
    my $redirect  = POTest::client_origin() . '/auth/idp/callback';
    my $verifier  = 'a-verifier-of-the-tests-own-making-0123456789abc';
    my $challenge = Crypt::JWS::b64url(Crypt::JWS::sha256($verifier));
    my (undef, $headers) = POTest::hit($idp_app, GET => '/authorize'
        . '?response_type=code&client_id=' . $MockIdP::CLIENT_ID
        . '&redirect_uri=' . Punk::OAuth2::uri_escape($redirect)
        . '&state=s&nonce=n-by-hand&code_challenge=' . $challenge
        . '&code_challenge_method=S256');
    my ($code) = $headers->{location} =~ /[?&]code=([^&]+)/;

    my $cold = Punk::OAuth2::Provider->new(idp => %provider_config);
    my $tokens = eval {
        $cold->exchange(undef, code => $code, redirect_uri => $redirect,
                        verifier => $verifier, nonce => 'n-by-hand');
    };
    ok $tokens && $tokens->id_claims,
        'exchange on a provider that has discovered nothing discovers first'
        or diag $@;
}

# ---- no endpoint is never a NULL handed on -----------------------------------
{
    my $cold = Punk::OAuth2::Provider->new(idp => %provider_config);
    my $url = eval { $cold->authorize_url(state => 's', nonce => 'n') };
    like $@, qr/oauth2 idp: no authorization endpoint.*ensure_endpoints/,
        'authorize_url before ensure_endpoints croaks, naming ensure_endpoints';
    $cold->ensure_endpoints(undef);
    like $cold->authorize_url(state => 's', nonce => 'n'),
        qr/\A\Q$MockIdP::ISSUER\E\/authorize\?/,
        'and builds the URL after it';
}

done_testing();
