use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Policy::Headers;
use Azure::SDK::Core::Policy::Telemetry;
use Azure::SDK::Core::Policy::Diagnostics;

sub make_request (%args) {
    my $url = delete $args{url} // 'https://example.test/resource';
    return Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => $url,
        %args,
    );
}

# Runs a single policy in isolation with a terminal $next that records the
# request as the transport would see it.
sub run_policy ($policy, $request, $context = undef) {
    $context //= Azure::SDK::Core::Context->new;
    my $reached;
    my $next = sub ($ctx, $req) {
        $reached = $req;
        return Azure::SDK::Core::Response->new(status => 200);
    };
    my $response = $policy->send($context, $request, $next);
    return ($response, $reached);
}

subtest 'telemetry sets a User-Agent when none is present' => sub {
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Telemetry->new(user_agent => 'azure-sdk-perl/test'),
        make_request(),
    );
    is($seen->header('user-agent'), 'azure-sdk-perl/test', 'user-agent applied');
};

subtest 'telemetry does not override a caller-supplied User-Agent' => sub {
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Telemetry->new(user_agent => 'azure-sdk-perl/test'),
        make_request(headers => { 'User-Agent' => 'caller/9.9' }),
    );
    is($seen->header('user-agent'), 'caller/9.9', 'caller user-agent preserved');
};

subtest 'default headers are applied but never override existing values' => sub {
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Headers->new(headers => {
            'x-ms-version' => '2025-01-05',
            'x-ms-keep'    => 'default',
        }),
        make_request(headers => { 'x-ms-keep' => 'caller' }),
    );
    is($seen->header('x-ms-version'), '2025-01-05', 'missing default header applied');
    is($seen->header('x-ms-keep'),    'caller',     'existing header not overridden by default');
};

subtest 'per-call context headers override defaults' => sub {
    my $context = Azure::SDK::Core::Context->new(
        options => { headers => { 'x-ms-version' => '2099-01-01' } },
    );
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Headers->new(headers => { 'x-ms-version' => '2025-01-05' }),
        make_request(),
        $context,
    );
    is($seen->header('x-ms-version'), '2099-01-01', 'per-call header wins over default');
};

subtest 'diagnostics reuses an existing client request id' => sub {
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Diagnostics->new(enabled => 0),
        make_request(headers => { 'x-ms-client-request-id' => 'caller-supplied-id' }),
    );
    is($seen->header('x-ms-client-request-id'), 'caller-supplied-id', 'existing request id preserved');
};

subtest 'diagnostics generates a uuid-shaped request id when absent' => sub {
    my $context = Azure::SDK::Core::Context->new;
    my (undef, $seen) = run_policy(
        Azure::SDK::Core::Policy::Diagnostics->new(enabled => 0),
        make_request(),
        $context,
    );
    like($seen->header('x-ms-client-request-id'), qr/\A[0-9a-f-]{36}\z/, 'request id generated');
    is($context->request_id, $seen->header('x-ms-client-request-id'), 'context and header share the id');
};

subtest 'diagnostics log lines redact the url query and never echo secrets' => sub {
    my @lines;
    run_policy(
        Azure::SDK::Core::Policy::Diagnostics->new(
            enabled => 1,
            logger  => sub ($line) { push @lines, $line },
        ),
        make_request(url => 'https://example.test/resource?sig=super-secret-signature'),
    );

    ok(scalar @lines, 'logger received output');
    unlike("@lines", qr/super-secret-signature/, 'secret query value never logged');
    like("@lines", qr/\Q?[redacted]\E/, 'query string redacted in logs');
};

done_testing();
