#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Praxo::Models ();
use Praxo::Errors ();
use Praxo::Adapters::OpenAICompatible;
use Praxo::Adapters::Anthropic;
use Praxo::Adapters::Gemini;
use Praxo::Adapters::Harmovela;
use Praxo::Adapters::MCP;
use Praxo::Adapters::MCPHTTP;
use Praxo::Adapters::Otel;

my ($scenario, $base) = @ARGV;
die "usage: http_integration.pl <scenario> <base-url>\n"
    unless defined $scenario && defined $base;

sub provider_request {
    return Praxo::Models::request(
        messages => [Praxo::Models::message_text('user', 'hi')],
    );
}

sub expect_error {
    my ($label, $expected, $body) = @_;
    my $error;
    eval { $body->(); 1 } or $error = $@;
    die "$label: expected $expected but call succeeded\n" unless $error;
    my $actual = Praxo::Errors::error_code($error);
    die "$label: expected $expected got '$actual' ($error)\n"
        unless $actual eq $expected;
}

sub check_providers {
    my ($prefix, $timeout) = @_;
    my $request = provider_request();
    my $openai = Praxo::Adapters::OpenAICompatible->new(
        base_url => "$base/$prefix", model => 'test', api_key => 'key',
        timeout => $timeout,
    );
    my $response = $openai->generate($request);
    die "openai generate content\n"
        unless ($response->{message}{content} // '') eq 'hello';
    my @deltas;
    $response = $openai->generate_stream($request, sub { push @deltas, $_[0] });
    die "openai stream content\n"
        unless join('', @deltas) eq 'hello'
            && ($response->{message}{content} // '') eq 'hello';

    my $anthropic = Praxo::Adapters::Anthropic->new(
        base_url => "$base/$prefix", model => 'claude-test', api_key => 'key',
        timeout => $timeout,
    );
    $response = $anthropic->generate($request);
    die "anthropic generate content\n"
        unless ($response->{message}{content} // '') eq 'hello';
    @deltas = ();
    $response = $anthropic->generate_stream($request, sub { push @deltas, $_[0] });
    die "anthropic stream content\n"
        unless join('', @deltas) eq 'hello'
            && ($response->{message}{content} // '') eq 'hello';

    my $gemini = Praxo::Adapters::Gemini->new(
        base_url => "$base/$prefix", model => 'test', api_key => 'key',
        timeout => $timeout,
    );
    $response = $gemini->generate($request);
    die "gemini generate content\n"
        unless ($response->{message}{content} // '') eq 'hello';
    @deltas = ();
    $response = $gemini->generate_stream($request, sub { push @deltas, $_[0] });
    die "gemini stream content\n"
        unless join('', @deltas) eq 'hello'
            && ($response->{message}{content} // '') eq 'hello';
}

sub event {
    return {
        type => 'tool.call',
        sessionId => 's1',
        runId => 'run-1',
        data => { name => 'echo' },
    };
}

sub metric_labels {
    return {
        code => 'AGENT_MAX_STEPS',
        category => 'resource',
        operation => 'run.execute',
    };
}

sub check_events {
    my ($prefix, $timeout) = @_;
    my $event = event();
    my $harmovela = Praxo::Adapters::Harmovela->new(
        base_url => "$base/$prefix", timeout => $timeout,
    );
    $harmovela->emit($event);
    my $otel = Praxo::Adapters::Otel->new(
        endpoint => "$base/$prefix/v1/traces",
        allowed_data_keys => ['name'],
        timeout => $timeout,
    );
    $otel->emit($event);
    my $metrics = Praxo::Adapters::OtelMetrics->new(
        endpoint => "$base/$prefix/v1/metrics",
        service_name => 'checkout',
        timeout => $timeout,
    );
    $metrics->record_failure(metric_labels());
}

if ($scenario eq 'provider_success') {
    check_providers('ok', 3);
} elsif ($scenario eq 'event_success') {
    check_events('ok', 3);
} elsif ($scenario eq 'mcp_success') {
    my $http = Praxo::Adapters::MCPHTTP->new(
        endpoint => "$base/ok/mcp",
        timeout => 3,
    );
    my $client = Praxo::Adapters::MCP->new(
        transport => $http,
        protocol_version => '2025-03-26',
    );
    $client->start;
    die "mcp protocol version\n"
        unless $client->protocol_version eq '2025-03-26';
    my $tools = $client->list_tools();
    die "mcp tools list\n"
        unless @$tools == 1 && ($tools->[0]{name} // '') eq 'echo';
    my $result = $client->call_tool('echo', { text => 'hi' });
    die "mcp call tool\n" unless defined $result && $result eq 'ok';
    $client->close;
} elsif ($scenario eq 'providers_redirect') {
    my $request = provider_request();
    expect_error('openai redirect', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::OpenAICompatible->new(
            base_url => "$base/redirect", model => 'test',
            api_key => 'key', timeout => 3,
        )->generate($request);
    });
    expect_error('anthropic redirect', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::Anthropic->new(
            base_url => "$base/redirect", model => 'claude-test',
            api_key => 'key', timeout => 3,
        )->generate($request);
    });
    expect_error('gemini redirect', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::Gemini->new(
            base_url => "$base/redirect", model => 'test',
            api_key => 'key', timeout => 3,
        )->generate($request);
    });
} elsif ($scenario eq 'events_redirect') {
    my $event = event();
    expect_error('harmovela redirect', 'HARMOVELA_HTTP', sub {
        Praxo::Adapters::Harmovela->new(
            base_url => "$base/redirect", timeout => 3,
        )->emit($event);
    });
    expect_error('otel redirect', 'OTEL_HTTP', sub {
        Praxo::Adapters::Otel->new(
            endpoint => "$base/redirect/v1/traces",
            allowed_data_keys => ['name'], timeout => 3,
        )->emit($event);
    });
    expect_error('otel metrics redirect', 'OTEL_HTTP', sub {
        Praxo::Adapters::OtelMetrics->new(
            endpoint => "$base/redirect/v1/metrics",
            service_name => 'checkout', timeout => 3,
        )->record_failure(metric_labels());
    });
} elsif ($scenario eq 'mcp_redirect') {
    expect_error('mcp redirect', 'MCP_TRANSPORT', sub {
        Praxo::Adapters::MCPHTTP->new(
            endpoint => "$base/redirect/mcp", timeout => 3,
        )->request('initialize', {});
    });
} elsif ($scenario eq 'providers_timeout') {
    my $request = provider_request();
    expect_error('openai timeout', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::OpenAICompatible->new(
            base_url => "$base/slow", model => 'test',
            api_key => 'key', timeout => 0.4,
        )->generate($request);
    });
    expect_error('anthropic timeout', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::Anthropic->new(
            base_url => "$base/slow", model => 'claude-test',
            api_key => 'key', timeout => 0.4,
        )->generate($request);
    });
    expect_error('gemini timeout', 'PROVIDER_HTTP', sub {
        Praxo::Adapters::Gemini->new(
            base_url => "$base/slow", model => 'test',
            api_key => 'key', timeout => 0.4,
        )->generate($request);
    });
} elsif ($scenario eq 'events_timeout') {
    my $event = event();
    expect_error('harmovela timeout', 'HARMOVELA_HTTP', sub {
        Praxo::Adapters::Harmovela->new(
            base_url => "$base/slow", timeout => 0.4,
        )->emit($event);
    });
    expect_error('otel timeout', 'OTEL_HTTP', sub {
        Praxo::Adapters::Otel->new(
            endpoint => "$base/slow/v1/traces",
            allowed_data_keys => ['name'], timeout => 0.4,
        )->emit($event);
    });
    expect_error('otel metrics timeout', 'OTEL_HTTP', sub {
        Praxo::Adapters::OtelMetrics->new(
            endpoint => "$base/slow/v1/metrics",
            service_name => 'checkout', timeout => 0.4,
        )->record_failure(metric_labels());
    });
} elsif ($scenario eq 'mcp_timeout') {
    expect_error('mcp timeout', 'MCP_TIMEOUT', sub {
        Praxo::Adapters::MCPHTTP->new(
            endpoint => "$base/slow/mcp", timeout => 0.4,
        )->request('initialize', {});
    });
} else {
    die "unknown scenario: $scenario\n";
}

print "ok $scenario\n";
