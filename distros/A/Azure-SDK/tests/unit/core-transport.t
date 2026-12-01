use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use Digest::SHA qw(hmac_sha256 sha256);
use MIME::Base64 qw(encode_base64);

use Azure::SDK::AppConfiguration::Hmac;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Core::Transport::Default;

# Minimal HTTP::Tiny-compatible stand-in that records the call and returns a
# scripted reply, so the transport can be tested without a network.
class FakeAgent {
    field $reply :param = { status => 200, headers => {}, content => '' };
    field $chunks :param = undef;
    field $last  :reader = undef;

    method request ($method, $url, $options) {
        $last = { method => $method, url => $url, options => $options };

        if (defined $chunks && ref $options->{data_callback} eq 'CODE') {
            for my $chunk ($chunks->@*) {
                $options->{data_callback}->($chunk, $reply);
            }
            return { $reply->%*, content => '' };
        }

        return $reply;
    }
}

class RecordingHandle {
    field $last :reader = undef;

    method write_request ($request) {
        $last = { $request->%*, headers => { $request->{headers}->%* } };
    }

    method read_response_header () {
        return {
            status => 200,
            reason => 'OK',
            protocol => 'HTTP/1.1',
            headers => { 'content-length' => 0 },
        };
    }

    method read_body ($callback, $response) { return 0; }
    method close () { }
}

subtest 'default transport maps request fields onto the agent call' => sub {
    my $agent = FakeAgent->new(
        reply => { status => 201, headers => { 'x-ms-request-id' => 'abc' }, content => 'hi' },
    );
    my $transport = Azure::SDK::Core::Transport::Default->new(agent => $agent);

    my $request = Azure::SDK::Core::Request->new(
        method  => 'put',
        url     => 'https://example.test/c/b',
        headers => { 'x-ms-version' => '2025-01-05' },
        body    => 'payload',
    );

    my $response = $transport->send($request);

    is($agent->last->{method}, 'PUT', 'method forwarded and normalized');
    is($agent->last->{url}, 'https://example.test/c/b', 'url forwarded');
    is($agent->last->{options}{headers}{'x-ms-version'}, '2025-01-05', 'headers forwarded');
    is($agent->last->{options}{content}, 'payload', 'body forwarded as content');

    isa_ok($response, 'Azure::SDK::Core::Response');
    is($response->status, 201, 'status wrapped into a Response');
    is($response->header('x-ms-request-id'), 'abc', 'response headers wrapped');
    is($response->body, 'hi', 'response body wrapped');
};

subtest 'default transport omits content when there is no body' => sub {
    my $agent = FakeAgent->new;
    my $transport = Azure::SDK::Core::Transport::Default->new(agent => $agent);

    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'https://example.test/c',
    );

    $transport->send($request);

    ok(!exists $agent->last->{options}{content}, 'no content key sent for a body-less request');
};

subtest 'default transport preserves logical Host without forwarding an override' => sub {
    my $agent = FakeAgent->new;
    my $transport = Azure::SDK::Core::Transport::Default->new(agent => $agent);
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url => 'https://example.test/c',
        headers => { Host => 'example.test', 'x-ms-date' => 'signed-date' },
    );
    $transport->send($request);
    ok(!exists $agent->last->{options}{headers}{host}, 'backend receives no Host override');
    is($request->header('host'), 'example.test', 'logical signing Host preserved');
    is($agent->last->{options}{headers}{'x-ms-date'}, 'signed-date', 'other headers preserved');
};

subtest 'default transport rejects a Host that differs from the URL' => sub {
    my $agent = FakeAgent->new;
    my $transport = Azure::SDK::Core::Transport::Default->new(agent => $agent);
    eval {
        $transport->send(Azure::SDK::Core::Request->new(
            method => 'GET',
            url => 'https://example.test/c',
            headers => { Host => 'other.test' },
        ));
    };
    like($@, qr/Host header must match/, 'unsupported override fails explicitly');
    ok(!defined $agent->last, 'mismatch rejected before backend call');
};

subtest 'HMAC signed Host matches real HTTP::Tiny wire headers' => sub {
    my @cases = (
        ['https://sample.azconfig.io', 'sample.azconfig.io'],
        ['https://SAMPLE.azconfig.io:443', 'sample.azconfig.io'],
        ['https://sample.azconfig.io:0443', 'sample.azconfig.io'],
        ['https://sample.azconfig.io:8443', 'sample.azconfig.io:8443'],
        ['https://sample.azconfig.io:08443', 'sample.azconfig.io:08443'],
        ['https://[::1]:443', '[::1]'],
    );
    for my $case (@cases) {
        my ($endpoint, $host) = $case->@*;
        my $handle = RecordingHandle->new;
        my $body = '{"value":"alpha"}';
        my $secret = 'transport-signing-fixture';
        my $signer = Azure::SDK::AppConfiguration::Hmac->new(
            credential_id => 'fixture-id',
            credential_secret => encode_base64($secret, ''),
            clock => sub { 0 },
        );
        my $transport = Azure::SDK::Core::Transport::Default->new(
            agent => HTTP::Tiny->new(keep_alive => 0),
        );
        my $request = Azure::SDK::Core::Request->new(
            method => 'PUT',
            url => "$endpoint/kv/key?api-version=1.0",
            body => $body,
        );
        # Exercise real HTTP::Tiny header preparation; replace only network I/O.
        no warnings 'redefine';
        local *HTTP::Tiny::_open_handle = sub { return $handle; };
        my $response = $signer->send(
            Azure::SDK::Core::Context->new,
            $request,
            sub ($context, $signed) { return $transport->send($signed); },
        );
        is($response->status, 200, "$endpoint accepted by real backend");
        next unless $response->status == 200;

        my $wire = $handle->last;
        is($wire->{headers}{host}, $host, "$endpoint automatic wire Host");
        is($request->header('host'), $host, "$endpoint canonical signing Host");
        my $content_hash = encode_base64(sha256($body), '');
        my $string_to_sign = join "\n",
            $wire->{method},
            $wire->{uri},
            join ';', $wire->{headers}{'x-ms-date'}, $wire->{headers}{host}, $content_hash;
        my $signature = encode_base64(hmac_sha256($string_to_sign, $secret), '');
        is(
            $wire->{headers}{authorization},
            'HMAC-SHA256 Credential=fixture-id'
                . '&SignedHeaders=x-ms-date;host;x-ms-content-sha256'
                . "&Signature=$signature",
            "$endpoint signature matches actual wire host/path",
        );
    }
};

subtest 'default transport enforces max_response_bytes while streaming' => sub {
    my $agent = FakeAgent->new(
        reply  => { status => 200, headers => {}, content => '' },
        chunks => [ '12345', '67890', 'x' ],
    );
    my $transport = Azure::SDK::Core::Transport::Default->new(
        agent              => $agent,
        max_response_bytes => 10,
    );

    eval {
        $transport->send(Azure::SDK::Core::Request->new(
            method => 'GET',
            url    => 'https://example.test/large',
        ));
    };
    my $error = $@;

    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->code, 'ResponseTooLarge', 'oversized response has a defined error code');
    like($error->message, qr/max_response_bytes of 10 bytes/, 'message names the configured cap');
    like($error->message, qr/after receiving 11 bytes/, 'message reports the observed byte count');
    like($error->message, qr/Increase ClientOptions max_response_bytes/, 'message gives the configuration fix');
};

subtest 'default transport rejects oversized Content-Length before buffering' => sub {
    my $agent = FakeAgent->new(
        reply  => { status => 200, headers => { 'content-length' => 11 }, content => '' },
        chunks => [ 'x' ],
    );
    my $transport = Azure::SDK::Core::Transport::Default->new(
        agent              => $agent,
        max_response_bytes => 10,
    );

    eval {
        $transport->send(Azure::SDK::Core::Request->new(
            method => 'GET',
            url    => 'https://example.test/large',
        ));
    };
    my $error = $@;

    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->code, 'ResponseTooLarge', 'Content-Length rejection uses the same error code');
    like($error->message, qr/Content-Length of 11 bytes exceeds configured max_response_bytes of 10 bytes/, 'message describes the header precheck');
};

subtest 'default transport returns a body exactly at the cap' => sub {
    my $agent = FakeAgent->new(
        reply  => { status => 200, headers => { 'content-length' => 10 }, content => '' },
        chunks => [ '12345', '67890' ],
    );
    my $transport = Azure::SDK::Core::Transport::Default->new(
        agent              => $agent,
        max_response_bytes => 10,
    );

    my $response = $transport->send(Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'https://example.test/at-cap',
    ));

    is($response->body, '1234567890', 'body at the configured byte cap is preserved');
};

# Item 1: the default transport enforces TLS certificate verification regardless
# of the bundled HTTP::Tiny default (older HTTP::Tiny defaulted to verify_SSL =>
# 0). When no agent is injected, the transport builds an HTTP::Tiny that verifies
# SSL, exposed through the agent reader.
{
    my $transport = Azure::SDK::Core::Transport::Default->new;
    my $verify = eval { $transport->agent->verify_SSL };
    ok($verify, 'default transport agent verifies TLS certificates');
}

done_testing();
