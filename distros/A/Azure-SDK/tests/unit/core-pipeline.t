use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use POSIX qw(strftime);

use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Error;
use Azure::SDK::Core::Pipeline;
use Azure::SDK::Core::Policy;
use Azure::SDK::Core::Policy::Telemetry;
use Azure::SDK::Core::Policy::Diagnostics;
use Azure::SDK::Core::Policy::Retry;

# Transport that accepts pre-built Response objects (needed for header-bearing responses).
class ResponseMockTransport {
    field $responses :param = [];

    method send ($request) {
        return shift @{$responses} // Azure::SDK::Core::Response->new(status => 200);
    }
}

# Mock transport records every attempt and returns scripted responses.
class MockTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, {
            method => $request->method,
            url    => $request->url,
            ua     => $request->header('user-agent'),
            rid    => $request->header('x-ms-client-request-id'),
        };
        my $status = shift @{$responses} // 200;
        return Azure::SDK::Core::Response->new(status => $status);
    }

    method seen ()  { return [@seen]; }
    method count () { return scalar @seen; }
}

# Per-test policy that runs a hook then delegates.
class TestPolicy :isa(Azure::SDK::Core::Policy) {
    field $hook :param;

    method send ($context, $request, $next) {
        $hook->();
        return $next->($context, $request);
    }
}

# Transport that dies a fixed number of times (a network/connection error
# thrown rather than returned as a 599 status) and then succeeds.
class ThrowingTransport {
    field $fail_times :param = 1;
    field @seen;

    method send ($request) {
        push @seen, 1;
        die "simulated transport failure\n" if @seen <= $fail_times;
        return Azure::SDK::Core::Response->new(status => 200);
    }

    method count () { return scalar @seen; }
}

class TerminalErrorTransport {
    field $calls_ref :param;

    method send ($request) {
        $$calls_ref++;
        Azure::SDK::Core::Error->new(
            message => 'Response body exceeded configured max_response_bytes of 10 bytes.',
            code    => 'ResponseTooLarge',
        )->throw;
    }
}

sub make_request () {
    return Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'https://example.test/resource',
    );
}

sub _http_date ($epoch) {
    return strftime('%a, %d %b %Y %H:%M:%S GMT', gmtime $epoch);
}

subtest 'policies run in order and reach the transport' => sub {
    my $transport = MockTransport->new;

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Telemetry->new(user_agent => 'azure-sdk-perl/test'),
            Azure::SDK::Core::Policy::Diagnostics->new(enabled => 0),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 200, 'default mock status returned');
    is($transport->count, 1, 'transport called once');
    is($transport->seen->[0]{ua}, 'azure-sdk-perl/test', 'telemetry applied user-agent');
    like($transport->seen->[0]{rid}, qr/\A[0-9a-f-]{36}\z/, 'diagnostics applied request id');
};

subtest 'retry re-runs per-try policies but not per-call policies' => sub {
    my $transport = MockTransport->new(responses => [503, 503, 200]);

    my $per_call_calls = 0;
    my $per_try_calls  = 0;

    my $per_call = TestPolicy->new(hook => sub { $per_call_calls++ });
    my $per_try  = TestPolicy->new(hook => sub { $per_try_calls++ });

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            $per_call,
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 3,
                sleeper     => sub ($s) { },
            ),
            $per_try,
        ],
        transport => $transport,
    );

    my $context  = Azure::SDK::Core::Context->new;
    my $response = $pipeline->send($context, make_request());

    is($response->status, 200, 'retry eventually returns success');
    is($transport->count, 3, 'transport attempted three times');
    is($per_call_calls, 1, 'per-call policy ran once');
    is($per_try_calls, 3, 'per-try policy ran on every attempt');
    is($context->attempt, 3, 'context recorded three attempts');
};

subtest 'retry gives up after max_retries' => sub {
    my $transport = MockTransport->new(responses => [500, 500, 500, 500, 500]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 500, 'final failing status returned');
    is($transport->count, 3, 'one initial attempt plus two retries');
};

subtest 'retry treats HTTP::Tiny 599 transport failures as transient' => sub {
    my $transport = MockTransport->new(responses => [599, 200]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 200, 'transport failure is retried to eventual success');
    is($transport->count, 2, 'one 599 failure plus one retry attempt');
};

subtest 'retry does not retry SDK-defined terminal errors' => sub {
    my $calls = 0;

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => TerminalErrorTransport->new(calls_ref => \$calls),
    );

    eval { $pipeline->send(Azure::SDK::Core::Context->new, make_request()); };
    my $error = $@;

    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->code, 'ResponseTooLarge', 'terminal SDK error is rethrown');
    is($calls, 1, 'terminal SDK error is not retried');
};

subtest 'retry honors Retry-After-Ms header from server' => sub {
    my @delays;

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(status => 429, headers => { 'retry-after-ms' => '2000' }),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 200, 'succeeds after retry');
    is(scalar @delays, 1, 'slept once');
    is($delays[0], 2.0, 'slept 2s derived from 2000ms header');
};

subtest 'retry honors Retry-After header (seconds)' => sub {
    my @delays;

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(status => 503, headers => { 'retry-after' => '5' }),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($delays[0], 5, 'slept 5s from Retry-After header');
};

subtest 'non-transient status codes are not retried' => sub {
    my $transport = MockTransport->new(responses => [404, 200]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 3,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 404, '404 returned as-is');
    is($transport->count, 1, 'no retry attempted for a non-transient status');
};

subtest 'max_retries of zero performs a single attempt' => sub {
    my $transport = MockTransport->new(responses => [503, 503]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 0,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 503, 'transient status returned after the single attempt');
    is($transport->count, 1, 'no retries performed when max_retries is zero');
};

subtest 'Retry-After-Ms is capped at 60 seconds' => sub {
    my @delays;

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(status => 429, headers => { 'retry-after-ms' => '120000' }),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($delays[0], 60, '120000ms is clamped to the 60s ceiling');
};

subtest 'invalid Retry-After falls back to exponential backoff' => sub {
    my @delays;

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(status => 503, headers => { 'retry-after' => 'soon' }),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                base_delay  => 0.5,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    # Bounded by the exponential ceiling so this stays correct once jitter (item
    # 5) is added; the point is the non-numeric header is ignored, not zeroed.
    cmp_ok($delays[0], '>', 0,   'a non-zero backoff was used');
    cmp_ok($delays[0], '<=', 0.5, 'non-numeric Retry-After ignored; bounded by base_delay');
};

subtest 'invalid Retry-After HTTP-date falls back to exponential backoff' => sub {
    my @delays;

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(
            status  => 503,
            headers => { 'retry-after' => 'Sun, 99 Jan 2025 25:61:61 GMT' },
        ),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                base_delay  => 0.5,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($response->status, 200, 'request completes after malformed HTTP-date is ignored');
    cmp_ok($delays[0], '>', 0, 'fallback uses a non-zero backoff');
    cmp_ok($delays[0], '<=', 0.5, 'fallback remains bounded by base_delay');
};

subtest 'a pipeline instance can be reused across multiple sends' => sub {
    # Protects the planned chain-memoization (item 8): caching the composed
    # policy chain must not break repeated sends, and each send must use its own
    # context and scripted response.
    my $transport = MockTransport->new(responses => [200, 500, 200]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Telemetry->new(user_agent => 'azure-sdk-perl/test'),
            Azure::SDK::Core::Policy::Diagnostics->new(enabled => 0),
        ],
        transport => $transport,
    );

    my $first  = $pipeline->send(Azure::SDK::Core::Context->new, make_request());
    my $second = $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    is($first->status,  200, 'first send succeeds');
    is($second->status, 500, 'second send sees the next scripted response');
    is($transport->count, 2, 'each send produced exactly one transport call');
    is($transport->seen->[1]{ua}, 'azure-sdk-perl/test', 'policies still apply on the second send');
};

# Item 2: a transport that dies (a connection/network error thrown instead of
# being reported as a 599 response) is retried like any other transient failure;
# the last exception is rethrown only once every attempt is exhausted.
{
    my $transport = ThrowingTransport->new(fail_times => 1);
    my $pipeline  = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                sleeper     => sub ($s) { },
            ),
        ],
        transport => $transport,
    );

    my $response = eval { $pipeline->send(Azure::SDK::Core::Context->new, make_request()) };
    is($response ? $response->status : undef, 200, 'request retried after a thrown transport error');
    is($transport->count, 2, 'one failed attempt plus one successful retry');
}

# Item 6: Retry-After may be an HTTP-date instead of delta-seconds (RFC 7231
# allows both). The date form is parsed and the policy sleeps max(0, date - now),
# capped at the 60s ceiling.
{
    my @delays;
    my $future = _http_date(time + 30);

    my $transport = ResponseMockTransport->new(responses => [
        Azure::SDK::Core::Response->new(status => 503, headers => { 'retry-after' => $future }),
        Azure::SDK::Core::Response->new(status => 200),
    ]);

    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 2,
                base_delay  => 0.5,
                sleeper     => sub ($s) { push @delays, $s },
            ),
        ],
        transport => $transport,
    );

    $pipeline->send(Azure::SDK::Core::Context->new, make_request());

    cmp_ok($delays[0] // 0, '>', 5, 'HTTP-date Retry-After produces a multi-second delay');
}

# Item 5: exponential backoff includes jitter so a fleet of clients does not
# retry in lockstep (thundering herd). The fallback delay uses equal jitter in
# [d/2, d], so independent clients sleep different amounts.
{
    my %seen;
    for (1 .. 8) {
        my $transport = MockTransport->new(responses => [503, 200]);
        my $pipeline  = Azure::SDK::Core::Pipeline->new(
            policies => [
                Azure::SDK::Core::Policy::Retry->new(
                    max_retries => 1,
                    base_delay  => 0.5,
                    sleeper     => sub ($s) { $seen{$s} = 1 },
                ),
            ],
            transport => $transport,
        );
        $pipeline->send(Azure::SDK::Core::Context->new, make_request());
    }

    cmp_ok(scalar keys %seen, '>', 1, 'first-attempt backoff varies between clients');
}

done_testing();
