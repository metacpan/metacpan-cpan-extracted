use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

# Nothing logged during a login, refresh or scope upgrade may identify a
# session or carry a secret: not the always-on warnings, and not the
# MOJO_OAUTH_DEBUG lines either. Identity and Resolver are mocked and
# ResourceClient isn't used, so their own log lines aren't covered here.
#
# DEBUG is a compile-time constant, so it has to be set before any module
# is loaded.
BEGIN {
    $ENV{MOJO_OAUTH_DEBUG} = 1;
    $ENV{MOJO_LOG_LEVEL}   = 'debug';
}

use Digest::SHA                                qw/sha256_hex/;
use Mojo::ATProto::OAuth                       qw//;
use Mojo::ATProto::OAuth::DPoP                 qw//;
use Mojo::ATProto::OAuth::Identity             qw//;
use Mojo::ATProto::OAuth::Resolver             qw//;
use Mojo::ATProto::OAuth::SessionStore::Memory qw//;
use Mojo::Exception                            qw//;
use Mojo::Log                                  qw//;
use Mojo::Promise                              qw//;
use Mojo::UserAgent                            qw//;
use Mojolicious::Lite;

package FailingDeleteStore {
    use Mojo::Base 'Mojo::ATProto::OAuth::SessionStore::Memory', -signatures;

    # sub($state) returning the arguments to die/reject with
    has 'delete_error' => undef;

    sub delete_auth_request($self, $state) {
        return $self->SUPER::delete_auth_request($state) unless $self->delete_error;
        die $self->delete_error->($state);
    }

    sub delete_auth_request_p($self, $state) {
        return Mojo::Promise->resolve unless $self->delete_error;
        return Mojo::Promise->reject($self->delete_error->($state));
    }
}

package UnprintableError {
    use overload '""' => sub { die "cannot stringify\n" }, 'bool' => sub { 1 }, fallback => 1;
    sub new($class) { return bless({}, $class) }
}

package UndefError {
    use overload '""' => sub { undef }, 'bool' => sub { 1 }, fallback => 1;
    sub new($class) { return bless({}, $class) }
}

package main;

my $DID    = 'did:plc:testuser';
my $ISSUER = 'https://auth.example.com';

# Every value that must stay out of the logs, by what it is. Failures
# report only the name, never the value or the log line.
my %secrets;
my $counter = 0;

sub fake_secret($kind) {
    my $value = join('-', 'fake', $kind, ++$counter, 'value');
    push @{$secrets{$kind}}, $value;
    return $value;
}

# Every logger in the distribution ends up here, including the
# file-scoped ones in DPoP.pm and ClientMetadata.pm.
my @lines;
my @warnings;
local $SIG{__WARN__} = sub($warning) { push @warnings, $warning };

{
    no warnings 'redefine';
    my $auth_meta = {
        issuer                                => $ISSUER,
        authorization_endpoint                => "$ISSUER/authorize",
        token_endpoint                        => '/token',
        pushed_authorization_request_endpoint => '/par',
    };
    my $identity = {
        did      => $DID,
        handle   => 'alice.example.com',
        services => {atproto_pds => {url => 'https://pds.example.com'}},
    };
    *Mojo::Log::append = sub($self, $message) { push @lines, $message };
    *Mojo::ATProto::OAuth::DPoP::secure_random_base64 = sub($class, $nbytes = 32) {
        return fake_secret({16 => 'state', 48 => 'pkce-verifier'}->{$nbytes} // 'random');
    };
    *Mojo::ATProto::OAuth::Identity::lookup                         = sub($self, $id)  { $identity };
    *Mojo::ATProto::OAuth::Identity::lookup_p                       = sub($self, $id)  { Mojo::Promise->resolve($identity) };
    *Mojo::ATProto::OAuth::Resolver::resolve_auth_server_url        = sub($self, $url) { $ISSUER };
    *Mojo::ATProto::OAuth::Resolver::resolve_auth_server_url_p      = sub($self, $url) { Mojo::Promise->resolve($ISSUER) };
    *Mojo::ATProto::OAuth::Resolver::resolve_auth_server_metadata   = sub($self, $url) { $auth_meta };
    *Mojo::ATProto::OAuth::Resolver::resolve_auth_server_metadata_p = sub($self, $url) { Mojo::Promise->resolve($auth_meta) };
}

# Demands a fresh DPoP nonce once per endpoint, so the retry lines are
# logged as well.
sub mock_auth_server() {
    my %nonce_sent;
    my $needs_nonce = sub($c) {
        return 0 if $nonce_sent{$c->req->url->path}++;
        $c->res->headers->header('DPoP-Nonce' => fake_secret('dpop-nonce'));
        $c->render(json => {error => 'use_dpop_nonce'}, status => 400);
        return 1;
    };

    my $app = Mojolicious::Lite->new;
    $app->log->level('fatal');
    $app->routes->post('/par' => sub($c) {
        return if $needs_nonce->($c);
        $c->render(json => {request_uri => fake_secret('request-uri')}, status => 201);
    });
    $app->routes->post('/token' => sub($c) {
        return if $needs_nonce->($c);
        $c->render(json => {
            sub           => $DID,
            scope         => 'atproto',
            access_token  => fake_secret('access-token'),
            refresh_token => fake_secret('refresh-token'),
        });
    });

    my $ua = Mojo::UserAgent->new;
    $ua->server->app($app);
    return $ua;
}

sub make_oauth() {
    %secrets = ();
    return Mojo::ATProto::OAuth->new(
        client_id    => 'https://app.example.com/client-metadata.json',
        callback_url => 'https://app.example.com/callback',
        ua           => mock_auth_server(),
        store        => FailingDeleteStore->new,
    );
}

# Calls $method, or its _p form when $async, and returns its result.
sub call_method($oauth, $async, $method, @args) {
    return $oauth->$method(@args) unless $async;
    my ($result, $error);
    $method .= '_p';
    $oauth->$method(@args)->then(sub($value) { $result = $value }, sub($err = undef) { $error = $err // 'undef' })->wait;
    die "$method was rejected\n" if defined($error);
    return $result;
}

# Returns the session and the state of the auth request it came from.
sub finish_login($oauth, $async) {
    my $state   = $oauth->store->last_state_for_issuer($ISSUER);
    my $session = call_method($oauth, $async, 'process_callback', {state => $state, iss => $ISSUER, code => fake_secret('authorization-code')});
    push @{$secrets{'session-id'}}, $session->{session_id};
    push @{$secrets{'private-key'}}, $session->{dpop_private_key_pem};
    return ($session, $state);
}

sub login($oauth, $async) {
    call_method($oauth, $async, 'start_auth_flow', identifier => 'alice.example.com');
    return finish_login($oauth, $async);
}

sub no_secrets_in($log, $what) {
    for my $kind (sort keys %secrets) {
        ok(!(grep { index($log, $_) >= 0 } @{$secrets{$kind}}), "$what: no $kind");
    }
    ok($log !~ /eyJ[\w-]+\.|PRIVATE KEY/, "$what: no JWT or PEM key");
    return;
}

sub warning_lines() { return grep { /\[warn\]/ } @lines }

my @delete_errors = (
    ['a string', sub($id) { "store broke on '$id' (key=$id), disk full\n" }, qr/store broke on '\[redacted\]' \(key=\[redacted\]\), disk full/],
    ['an exception object', sub($id) { Mojo::Exception->new("store broke on '$id', disk full") }, qr/store broke on '\[redacted\]', disk full/],
    ['an undef-stringifying object', sub($id) { UndefError->new }, qr/unknown error/],
    ['an unprintable object', sub($id) { UnprintableError->new }, qr/unknown error/],
);

for my $async (0, 1) {
    my $form = $async ? 'process_callback_p' : 'process_callback';
    my @cases = @delete_errors;
    push @cases, ['undef', sub($id) { undef }, qr/unknown error/], ['nothing', sub($id) { () }, qr/unknown error/],
        ['two values', sub($id) { ("store broke on '$id', disk full\n", 'fake detail') }, qr/store broke on '\[redacted\]', disk full/] if $async;

    for my $case (@cases) {
        my ($name, $error, $expected) = @$case;
        subtest "$form: auth request delete fails with $name" => sub {
            my $oauth = make_oauth();
            $oauth->store->delete_error($error);
            @lines = @warnings = ();

            my ($session) = login($oauth, $async);
            is($session->{account_did}, $DID, 'the callback still returns the session');

            my @logged = warning_lines();
            is(scalar(@logged), 1, 'one warning logged');
            ok(($logged[0] // '') =~ /failed to delete auth request info: $expected/, 'it keeps the rest of the error');
            no_secrets_in(join('', @logged), 'warning');
            is(scalar(@warnings), 0, 'no Perl warnings');
        };
    }

    subtest "$form: auth request delete fails in a scope upgrade" => sub {
        my $oauth = make_oauth();
        my ($session) = login($oauth, $async);

        $oauth->store->delete_error(sub($id) { "store broke on $id for $session->{session_id}, disk full\n" });
        @lines = @warnings = ();
        call_method($oauth, $async, 'start_scope_upgrade', $session, ['account:email']);
        my ($upgraded, $state) = finish_login($oauth, $async);

        is($upgraded->{account_did}, $DID, 'the callback still returns the session');
        ok($upgraded->{session_id} eq $session->{session_id}, 'under the session ID it had');
        ok($state ne $session->{session_id}, 'which differs from the state');
        my @logged = warning_lines();
        is(scalar(@logged), 1, 'one warning logged');
        ok(($logged[0] // '') =~ /store broke on \[redacted\] for \[redacted\], disk full/, 'both IDs are replaced');
        no_secrets_in(join('', @logged), 'warning');
        is(scalar(@warnings), 0, 'no Perl warnings');
    };

    subtest 'debug lines, ' . ($async ? 'async' : 'sync') => sub {
        my $oauth = make_oauth();
        @lines = @warnings = ();

        my ($session, $state) = login($oauth, $async);
        my $stale = {%$session};
        call_method($oauth, $async, 'refresh_tokens', $session);
        call_method($oauth, $async, 'refresh_tokens', $stale);
        call_method($oauth, $async, 'start_scope_upgrade', $session, ['account:email']);
        my (undef, $upgrade_state) = finish_login($oauth, $async);

        my $log = join('', @lines);
        no_secrets_in($log, 'debug log');
        is(scalar(@warnings), 0, 'no Perl warnings');

        # One line per call site, each naming its session by hash.
        my $p    = $async ? '_p' : '';
        my $id   = substr(sha256_hex($state), 0, 12);
        my $id2  = substr(sha256_hex($upgrade_state), 0, 12);
        my $save = $async ? '_finish_callback_p' : 'process_callback';
        for my $expected (
            "send_auth_request$p: PAR succeeded, state=$id",
            "start_auth_flow$p: auth request persisted, state=$id",
            "process_callback$p: state=$id iss=$ISSUER",
            "send_initial_token_request$p: exchanging code for tokens (state=$id)",
            "$save: session saved, account_did=$DID session_id=$id",
            "refresh_tokens$p: account_did=$DID session_id=$id",
            "refresh_tokens$p: succeeded and persisted, session_id=$id",
            "refresh_tokens: already refreshed elsewhere, session_id=$id",
            "start_scope_upgrade$p: session_id=$id requesting",
            "process_callback$p: state=$id2 iss=$ISSUER",
            "_apply_scope_upgrade_merge$p: landing on existing session_id=$id",
        ) {
            ok(index($log, $expected) >= 0, 'logged: ' . ($expected =~ s/(?:state|session_id)=\K\w+/<hash>/r));
        }
    };
}

subtest '_log_id and _redacted_error edge cases' => sub {
    my $oauth = make_oauth();
    @warnings = ();
    is($oauth->_log_id(undef), 'none', 'undef has no hash');
    like($oauth->_log_id("fake-\x{263a}"), qr/\A[0-9a-f]{12}\z/, 'wide characters are hashed');
    is($oauth->_redacted_error('a.c abc', 'a.c'), '[redacted] abc', 'IDs are matched literally');
    is($oauth->_redacted_error('x abc ab', 'ab', 'abc'), 'x [redacted] [redacted]', 'an ID inside another one leaves no remainder');
    is($oauth->_redacted_error('disk full', '', undef), 'disk full', 'empty and undef IDs match nothing');
    is(scalar(@warnings), 0, 'no Perl warnings');
};

done_testing;
