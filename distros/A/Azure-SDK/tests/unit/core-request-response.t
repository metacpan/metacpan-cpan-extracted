use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use_ok('Azure::SDK::Core::Request');
use_ok('Azure::SDK::Core::Response');
use_ok('Azure::SDK::Core::Context');

subtest 'request normalizes method and is case-insensitive on headers' => sub {
    my $request = Azure::SDK::Core::Request->new(
        method  => 'get',
        url     => 'https://example.test/path',
        headers => { 'X-Ms-Version' => '2025-01-05' },
    );

    is($request->method, 'GET', 'method upcased');
    is($request->header('x-ms-version'), '2025-01-05', 'header lookup is case-insensitive');

    $request->set_header('Authorization', 'Bearer abc');
    is($request->header('authorization'), 'Bearer abc', 'set_header stores case-insensitively');

    $request->set_url('https://example.test/path?comp=list');
    is($request->url, 'https://example.test/path?comp=list', 'set_url replaces url');

    $request->with_body('payload');
    is($request->body, 'payload', 'with_body sets body');
};

subtest 'request handles HTTP header container edge cases' => sub {
    my $request = Azure::SDK::Core::Request->new(
        method  => 'GET',
        url     => 'https://example.test/path',
        headers => { 'X-Multi' => [ 'one', 'two' ] },
    );

    is($request->header('x-multi'), 'one, two', 'multiple header values are exposed in HTTP order');

    eval {
        Azure::SDK::Core::Request->new(
            method  => 'GET',
            url     => 'https://example.test/path',
            headers => { 'X-Unsafe' => "good\r\nInjected: bad" },
        );
    };
    like($@, qr/Invalid characters in X-Unsafe header/, 'constructor rejects CRLF header injection');

    eval { $request->set_header('X-Unsafe', "good\nInjected: bad"); };
    like($@, qr/Invalid characters in X-Unsafe header/, 'set_header rejects CRLF header injection');

    for my $case (
        [ constructor => "good\0bad" ],
        [ mutation    => "good\x01bad" ],
        [ list_value  => [ 'good', "bad\x7f" ] ],
    ) {
        my ($label, $value) = $case->@*;
        eval {
            if ($label eq 'constructor') {
                Azure::SDK::Core::Request->new(
                    method  => 'GET',
                    url     => 'https://example.test/path',
                    headers => { 'X-Control' => $value },
                );
            }
            else {
                $request->set_header('X-Control', $value);
            }
        };
        like(
            $@,
            qr/Invalid characters in X-Control header/,
            "rejects invalid control bytes in $label header values",
        );
    }

    eval { $request->set_header('X-Tab', "one\ttwo"); };
    is($@, '', 'horizontal tab remains permitted in a header value');
    is($request->header('X-Tab'), "one\ttwo", 'permitted horizontal tab is retained');

    for my $name ( 'Bad Name', 'Bad:Name', "Bad\tName", '' ) {
        eval { $request->set_header($name, 'value'); };
        like($@, qr/Invalid header name/, "rejects malformed header name '$name'");
    }
};

subtest 'request validates required fields' => sub {
    my $err = eval { Azure::SDK::Core::Request->new(url => 'https://x'); 1 };
    ok(!$err, 'missing method throws');
    like($@, qr/requires a method/, 'method error message');

    eval { Azure::SDK::Core::Request->new(method => 'GET'); };
    like($@, qr/requires a url/, 'url error message');
};

subtest 'request rejects invalid HTTP methods' => sub {
    eval {
        Azure::SDK::Core::Request->new(
            method => "GET\r\nInjected: bad",
            url    => 'https://example.test/path',
        );
    };
    like($@, qr/invalid HTTP method/, 'constructor rejects CRLF in method');

    eval {
        Azure::SDK::Core::Request->new(
            method => 'GET2',
            url    => 'https://example.test/path',
        );
    };
    like($@, qr/invalid HTTP method/, 'constructor rejects digits in method');

    my $request = eval {
        Azure::SDK::Core::Request->new(
            method => 'delete',
            url    => 'https://example.test/path',
        );
    };
    ok(!$@, 'legitimate lower-case method is accepted');
    is($request->method, 'DELETE', 'legitimate method is normalized');
};

subtest 'request rejects invalid characters in url' => sub {
    eval {
        Azure::SDK::Core::Request->new(
            method => 'GET',
            url    => "https://example.test/path\r\nInjected: bad",
        );
    };
    like($@, qr/invalid characters in url/, 'constructor rejects CRLF in url');

    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'https://example.test/path',
    );

    eval { $request->set_url("https://example.test/path?\r\nInjected: bad"); };
    like($@, qr/invalid characters in url/, 'set_url rejects CRLF injection');

    $request->set_url('https://example.test/path?comp=list&x=1');
    is(
        $request->url,
        'https://example.test/path?comp=list&x=1',
        'set_url still accepts printable, already-composed urls'
    );
};

subtest 'response helpers' => sub {
    my $ok = Azure::SDK::Core::Response->new(
        status  => 200,
        headers => { 'Content-Type' => 'application/json' },
        body    => '{"a":1}',
    );

    ok($ok->is_success, '2xx is success');
    is($ok->header('content-type'), 'application/json', 'response header case-insensitive');
    is_deeply($ok->decoded_json, { a => 1 }, 'decoded_json parses body');

    my $fail = Azure::SDK::Core::Response->new(status => 404);
    ok(!$fail->is_success, '404 is not success');
    is($fail->decoded_json, undef, 'empty body decodes to undef');
};

subtest 'context tracks request id and attempts' => sub {
    my $context = Azure::SDK::Core::Context->new(options => { timeout => 30 });

    is($context->options_for('timeout'), 30, 'options_for returns set value');
    is($context->options_for('missing', 'fallback'), 'fallback', 'options_for returns default');

    is($context->attempt, 0, 'attempt starts at zero');
    is($context->begin_attempt, 1, 'begin_attempt increments');
    is($context->begin_attempt, 2, 'begin_attempt increments again');

    $context->set_request_id('rid-123');
    is($context->request_id, 'rid-123', 'request id stored');
};

done_testing();
