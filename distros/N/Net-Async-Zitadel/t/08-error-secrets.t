#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Future;
use HTTP::Response;
use JSON::MaybeXS qw(encode_json);

use Net::Async::Zitadel::OIDC;
use Net::Async::Zitadel::Management;

# An HTTP client that lets a coderef answer the real requests.
{
    package Local::HTTP;
    sub new { my ($class, $answer) = @_; bless { answer => $answer }, $class }
    sub GET {
        Future->done(HTTP::Response->new(200, 'OK', [], JSON::MaybeXS::encode_json(\%main::doc)));
    }
    sub do_request {
        my ($self, %args) = @_;
        Future->done($self->{answer}->($args{request}));
    }
}

# Every secret below contains "SeKreT"; no part of an error may show it.
my $PAT    = 'SeKreT-pat_0123';
my $CLIENT = "SeKreT client p\@ss/w+rd=&\"\x{fc}";
my $ACCESS = 'SeKreT.access.token';
my $PASS   = "SeKreT pass\x{fc}\"word%";

sub no_secret {
    my ($err, $what) = @_;
    my $all = join "\n", grep { defined } "$err", $err->message, $err->api_message;
    unlike $all, qr/SeKreT/i, "$what: no secret";
    unlike $all, qr/U2VLcmVU/, "$what: no base64 secret";
    return $all;
}

# A page of a proxy that mirrors the request it could not forward, once as it
# was sent and once URL-decoded.
sub mirror {
    my ($req) = @_;
    my $body  = $req->content;
    my $plain = $body;
    # Only a form body is URL-encoded; decoding a JSON one would turn a "+"
    # of a secret into a space, which is no longer what the client sent.
    if (($req->content_type // '') eq 'application/x-www-form-urlencoded') {
        $plain =~ s/\+/ /g;
        $plain =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
    }
    return HTTP::Response->new(502, 'Bad Gateway', [ 'Content-Type' => 'text/html' ],
        join "\n", '<html>', $req->header('Authorization') // '', $body, $plain);
}

sub page {
    my ($status, $body, $type) = @_;
    return HTTP::Response->new($status, $status == 200 ? 'OK' : 'Bad Gateway',
        [ 'Content-Type' => $type // 'text/html; charset=utf-8' ], $body);
}

our %doc = (
    issuer                 => 'https://z.example.com',
    jwks_uri               => 'https://z.example.com/keys',
    token_endpoint         => 'https://z.example.com/token',
    userinfo_endpoint      => 'https://z.example.com/userinfo',
    introspection_endpoint => 'https://z.example.com/introspect',
);

my @leaky_2xx = (
    [ 'form body'      => 'access_token=SeKreT-new&token_type=Bearer' ],
    [ 'truncated JSON' => '{"clientId":"1","clientSecret":"SeKreT-idp' ],
);

sub error_of {
    my ($code) = @_;
    my $f = $code->();
    return $f->is_failed ? ($f->failure)[0] : undef;
}

sub oidc {
    Net::Async::Zitadel::OIDC->new(issuer => 'https://z.example.com', http => Local::HTTP->new($_[0]));
}

sub mgmt {
    Net::Async::Zitadel::Management->new(
        base_url => 'https://z.example.com', token => $PAT, http => Local::HTTP->new($_[0]),
    );
}

my @oidc = (
    [ userinfo => sub { $_[0]->userinfo_f($ACCESS) } ],
    [ introspect => sub { $_[0]->introspect_f($ACCESS, client_id => 'i', client_secret => $CLIENT) } ],
    [ token => sub { $_[0]->token_f(grant_type => 'password', username => 'u', password => $PASS) } ],
    [ client_credentials => sub { $_[0]->client_credentials_token_f(client_id => 'i', client_secret => $CLIENT) } ],
    [ refresh_token => sub { $_[0]->refresh_token_f('SeKreT refresh/1', client_secret => $CLIENT) } ],
    [ exchange_code => sub { $_[0]->exchange_authorization_code_f(
        code => 'SeKreT-code', redirect_uri => 'https://a/cb', code_verifier => 'SeKreT-verifier') } ],
    [ assertion => sub { $_[0]->token_f(grant_type => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion => 'SeKreT.assertion.sig', client_assertion => 'SeKreT.client.assertion') } ],
);

my @management = (
    [ get_user => sub { $_[0]->get_user_f('u1') } ],
    [ set_password => sub { $_[0]->set_password_f('u1', password => $PASS) } ],
    [ create_human_user => sub { $_[0]->create_human_user_f(user_name => 'a', first_name => 'A',
        last_name => 'B', email => 'a@b', password => $PASS) } ],
    [ create_oidc_idp => sub { $_[0]->create_oidc_idp_f(name => 'n', client_id => 'i',
        client_secret => $CLIENT, issuer => 'https://i') } ],
    [ create_ldap_idp => sub { $_[0]->create_ldap_idp_f(name => 'n', servers => ['s'], base_dn => 'd',
        bind_dn => 'b', bind_password => $PASS, user_base => 'u', user_object_classes => ['c'],
        user_filters => ['f']) } ],
    [ create_apple_idp => sub { $_[0]->create_apple_idp_f(client_id => 'i', team_id => 't',
        key_id => 'k', private_key => 'SeKreT-private-key') } ],
);

# An answer that is not successful keeps the start of its body, without what
# the client sent in secret.
for my $case (@oidc) {
    my ($name, $call) = @$case;
    my $err = error_of(sub { $call->(oidc(\&mirror)) });
    isa_ok $err, 'Net::Async::Zitadel::Error::API', "$name, mirrored request";
    like no_secret($err, "$name, mirrored request"), qr/\[redacted\]/, "$name: says redacted";
    like $err->api_message, qr/\A<html>/, "$name: keeps the start of the body";
}
for my $case (@management) {
    my ($name, $call) = @$case;
    my $err = error_of(sub { $call->(mgmt(\&mirror)) });
    isa_ok $err, 'Net::Async::Zitadel::Error::API', "$name, mirrored request";
    like no_secret($err, "$name, mirrored request"), qr/Bearer \[redacted\]/, "$name: says redacted";
}

# A secret that crosses the 200 character mark is redacted before the cut.
{
    my $long = sub { page(502, ('x' x 190) . $PAT . ('y' x 100)) };
    no_secret(error_of(sub { mgmt($long)->get_user_f('u1') }), 'secret across the cut');
    my $err = error_of(sub { oidc(sub { page(502, ('x' x 190) . $ACCESS . ('y' x 100)) })->userinfo_f($ACCESS) });
    no_secret($err, 'secret across the cut, OIDC');
}

# A JSON error body that repeats a secret.
{
    my $err = error_of(sub {
        oidc(sub { page(400, encode_json({ error_description => "bad secret $CLIENT" }), 'application/json') })
            ->client_credentials_token_f(client_id => 'i', client_secret => $CLIENT) });
    is $err->api_message, 'bad secret [redacted]', 'OAuth error_description is redacted';
    $err = error_of(sub {
        mgmt(sub { page(400, encode_json({ message => "rejected $PAT" }), 'application/json') })
            ->get_user_f('u1') });
    is $err->api_message, 'rejected [redacted]', 'Management message is redacted';
}

# A successful answer that is not JSON: status, content type and length only.
for my $case (@leaky_2xx) {
    my ($what, $body) = @$case;
    my $summary = '200 OK, Content-Type text/html, length ' . length $body;
    my $answer = sub { page(200, $body) };
    my @calls = (
        [ Management => 'API', sub { mgmt($answer)->get_user_f('u1') } ],
        [ OIDC => 'Token endpoint', sub { oidc($answer)->token_f(grant_type => 'client_credentials') } ],
    );
    for my $call (@calls) {
        my ($client, $label, $code) = @$call;
        my $err = error_of($code);
        isa_ok $err, 'Net::Async::Zitadel::Error::API', "$client, $what";
        is "$err", "$label response is not valid JSON: $summary", "$client, $what: message";
        is $err->api_message, $summary, "$client, $what: api_message";
        no_secret($err, "$client, $what");
    }
}

done_testing;
