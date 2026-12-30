#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use JSON::MaybeXS qw(encode_json);
use Future;
use IO::Async::Loop;
use IO::Socket::INET;
use Net::Async::HTTP;

use Net::Async::Zitadel::OIDC;
use Net::Async::Zitadel::Error;

{
    package Local::Response;
    sub new { my ($class, %args) = @_; bless \%args, $class }
    sub is_success      { $_[0]->{is_success} }
    sub status_line     { $_[0]->{status_line} }
    sub decoded_content { $_[0]->{decoded_content} // '' }
}

{
    package Local::MockHTTP;
    sub new { my ($class, @futures) = @_; bless { queue => [@futures] }, $class }
    sub GET        { shift @{ $_[0]{queue} } }
    sub do_request { shift @{ $_[0]{queue} } }
}

sub res {
    my ($success, $status, $body) = @_;
    Future->done(Local::Response->new(
        is_success => $success, status_line => $status, decoded_content => $body,
    ));
}

my %doc = (
    issuer                 => 'https://z.example.com',
    jwks_uri               => 'https://z.example.com/keys',
    token_endpoint         => 'https://z.example.com/token',
    userinfo_endpoint      => 'https://z.example.com/userinfo',
    introspection_endpoint => 'https://z.example.com/introspect',
);

sub discovery_ok { res(1, '200 OK', encode_json(\%doc)) }

sub oidc {
    Net::Async::Zitadel::OIDC->new(
        issuer => 'https://z.example.com',
        http   => Local::MockHTTP->new(@_),
    );
}

sub failure {
    my ($f) = @_;
    return undef unless $f->is_failed;
    return ($f->failure)[0];
}

my @endpoints = (
    [ 'UserInfo',       sub { $_[0]->userinfo_f('at') } ],
    [ 'Introspection',  sub { $_[0]->introspect_f('the-token', client_id => 'i', client_secret => 'the-secret') } ],
    [ 'Token endpoint', sub { $_[0]->token_f(grant_type => 'client_credentials') } ],
);

# An answer that is not successful is an API error with the server's reason.
my @bodies = (
    [ encode_json({ error => 'invalid_grant', error_description => 'code expired' }), 'code expired' ],
    [ encode_json({ error => 'invalid_client' }), 'invalid_client' ],
    [ '{"other":1}', '{"other":1}' ],
    [ 'x' x 500, ('x' x 200) . '...' ],
    [ '', undef ],
);

for my $endpoint (@endpoints) {
    my ($label, $call) = @$endpoint;
    for my $case (@bodies) {
        my ($body, $message) = @$case;
        my $err = failure($call->(oidc(discovery_ok(), res(0, '400 Bad Request', $body))));
        my $what = "$label, body " . substr($body, 0, 30);
        isa_ok $err, 'Net::Async::Zitadel::Error::API', $what;
        next unless ref $err && $err->isa('Net::Async::Zitadel::Error::API');
        is "$err", "$label failed: 400 Bad Request", "$what: message";
        is $err->http_status, '400 Bad Request', "$what: http_status";
        is $err->api_message, $message, "$what: api_message";
    }

    # No answer at all is a network error.
    my $err = failure($call->(oidc(discovery_ok(), Future->fail('Connection refused', 'connect'))));
    isa_ok $err, 'Net::Async::Zitadel::Error::Network', "$label without an answer";
    like "$err", qr/^\Q$label\E failed: Connection refused/, "$label: transport reason";
}

# Discovery and JWKS without an answer are network errors too.
{
    my $err = failure(oidc(Future->fail('Timed out', 'timeout'))->discovery_f);
    isa_ok $err, 'Net::Async::Zitadel::Error::Network', 'Discovery without an answer';
    $err = failure(oidc(discovery_ok(), Future->fail('Timed out', 'timeout'))->jwks_f);
    isa_ok $err, 'Net::Async::Zitadel::Error::Network', 'JWKS without an answer';
}

# A successful answer that is not JSON is an API error.
{
    my $html = '<html>' . ('x' x 500) . '</html>';
    my @all = (
        [ 'Discovery', sub { $_[0]->discovery_f }, 0 ],
        [ 'JWKS',      sub { $_[0]->jwks_f },      1 ],
        map { [ @$_, 1 ] } @endpoints,
    );
    for my $case (@all) {
        my ($label, $call, $needs_discovery) = @$case;
        for my $body ($html, '') {
            my $oidc = oidc(($needs_discovery ? discovery_ok() : ()), res(1, '200 OK', $body));
            my $err = failure($call->($oidc));
            my $what = "$label, " . (length $body ? 'HTML' : 'empty') . ' 2xx body';
            isa_ok $err, 'Net::Async::Zitadel::Error::API', $what;
            next unless ref $err && $err->isa('Net::Async::Zitadel::Error::API');
            like "$err", qr/^\Q$label\E response is not valid JSON: /, "$what: message";
            is $err->http_status, '200 OK', "$what: http_status";
            is $err->api_message,
                '200 OK, Content-Type unknown, length ' . length $body,
                "$what: api_message";
        }
    }
}

# An http client with fail_on_error fails the Future for an answer.
{
    my $answer = Local::Response->new(
        is_success      => 0,
        status_line     => '401 Unauthorized',
        decoded_content => encode_json({ error => 'invalid_token' }),
    );
    my $err = failure(oidc(discovery_ok(), Future->fail('401 Unauthorized', 'http', $answer))
        ->userinfo_f('at'));
    isa_ok $err, 'Net::Async::Zitadel::Error::API', 'failed Future that carries the answer';
    is ref $err && $err->can('api_message') && $err->api_message, 'invalid_token',
        'with its api_message';
}

# A real Net::Async::HTTP and a port nobody listens on.
{
    my $socket = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1)
        or die "no local socket: $!";
    my $port = $socket->sockport;
    close $socket;

    my $loop = IO::Async::Loop->new;
    my $http = Net::Async::HTTP->new(fail_on_error => 0, timeout => 10);
    $loop->add($http);
    my $f = Net::Async::Zitadel::OIDC->new(
        issuer => "http://127.0.0.1:$port",
        http   => $http,
    )->discovery_f;
    $f->await;
    isa_ok failure($f), 'Net::Async::Zitadel::Error::Network', 'refused connection';
}

done_testing;
