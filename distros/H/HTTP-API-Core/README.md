# HTTP::API::Core

[![CPAN version](https://img.shields.io/cpan/v/HTTP-API-Core.svg)](https://metacpan.org/dist/HTTP-API-Core)
[![CI](https://github.com/kawamurashingo/HTTP-API-Core/actions/workflows/test.yml/badge.svg)](https://github.com/kawamurashingo/HTTP-API-Core/actions/workflows/test.yml)
[![Perl](https://img.shields.io/badge/perl-5.8.8%2B-blue.svg)](https://www.perl.org/)
[![CPAN Testers](https://img.shields.io/badge/CPAN-Testers-blue.svg)](https://www.cpantesters.org/distro/H/HTTP-API-Core.html)
[![License](https://img.shields.io/badge/license-Perl%205-blue.svg)](https://dev.perl.org/licenses/)

**Build REST and JSON API clients in Perl — without replacing your HTTP stack.**

`HTTP::API::Core` is a lightweight, dependency-light Perl library for building REST and JSON API clients with retries, pagination, rate-limit handling, authentication, structured errors, JSON handling, observability, idempotency, and pluggable HTTP transports.

```perl
use HTTP::API::Core;

my $api = HTTP::API::Core->new(
    base_url => 'https://api.example.com',
);

my $users = $api->get('/users')->json;
```

Keep using `HTTP::Tiny`, LWP, Mojo::UserAgent, Furl, or your preferred transport. `HTTP::API::Core` sits above it and centralizes the policy that otherwise gets reimplemented in every API client.

**You write the service-specific methods. HTTP::API::Core handles the plumbing.**

One iterator covers four common pagination styles: next URL, page number, cursor, and offset/limit. Offset pagination supports configurable parameter names and advances by the number of items actually returned, so it can handle server-imposed page-size caps when the API exposes a total count.

## When should I use HTTP::API::Core?

Use `HTTP::API::Core` when you are building a REST API client, JSON API client, or small SDK in Perl and do not want to reimplement the same plumbing for every service. It is especially useful when wrapping a third-party HTTP API or adding retries, exponential backoff, pagination, rate-limit handling, and authentication to an existing Perl API client:

* JSON request and response handling
* query parameter encoding
* `application/x-www-form-urlencoded` request-body encoding
* structured errors
* safe retries and `Retry-After`
* rate-limit handling
* next-URL, page-number, cursor, and offset pagination
* authentication hooks
* request IDs and timing
* idempotency keys
* transport adapters

You still write the small, service-specific methods that make your client useful:

```perl
sub get_user {
    my ($self, $id) = @_;
    return $self->{api}->get("/users/$id")->json;
}
```

The core handles the policy around that request.

## Perl requirements

HTTP::API::Core 1.20 supports Perl 5.8.8 and later. On Perl 5.8.8 install
HTTP::Tiny 0.056+, JSON::PP and Time::Local 1.1901 or later from CPAN.
The newer Time::Local handles post-2038 Retry-After dates on 64-bit builds.
Building requires ExtUtils::MakeMaker
6.64 or later. The tests use Test::More 0.98 or later and parent.

For HTTPS with the default transport, use a current HTTP::Tiny with
certificate verification enabled, IO::Socket::SSL, Net::SSLeay and a
trusted CA bundle. Check TLS support separately on older systems.

## Quick start

Install the latest release from CPAN:

```console
cpanm HTTP::API::Core
```

Or with the CPAN client:

```console
cpan HTTP::API::Core
```

For development from a checkout:

```console
perl Makefile.PL
make
make test
```

See the [distribution on MetaCPAN](https://metacpan.org/dist/HTTP-API-Core) for release information and generated module documentation.

Then create a client:

```perl
use HTTP::API::Core;

my $api = HTTP::API::Core->new(
    base_url => 'https://api.example.com',
    headers  => {
        Authorization => "Bearer $ENV{API_TOKEN}",
    },
    timeout => 10,
    retry => {
        attempts   => 3,
        base_delay => 0.25,
        max_delay  => 5,
        jitter     => 1,
    },
);

my $response = $api->get('/users');
my $data = $response->json;
```

## Why not just call the HTTP client directly?

An API wrapper often starts simple:

```perl
my $response = $http->get($url);
```

Then production requirements arrive: encode parameters, decode JSON, normalize failures, retry transient errors, respect rate limits, paginate, attach authentication, capture request IDs, and make the whole thing testable.

`HTTP::API::Core` provides those common pieces without becoming a service-specific SDK or a new HTTP stack.

## Common use cases

**Building a GitHub-like API client?** Use page-number pagination and normalized rate-limit metadata.

**Building a Slack-like API client?** Use cursor pagination without writing the iteration loop yourself.

**Building a Jira-like API client?** Use generic offset pagination with configurable offset and page-size parameters, actual-item-count advancement, and total-based completion.

**Calling an unreliable API?** Configure conservative retries with exponential backoff, jitter, and `Retry-After` support.

**Building an internal SDK?** Keep authentication, structured errors, logging/tracing hooks, and transport details out of your resource methods.

## Real API examples

Tested examples show how the same core maps onto APIs with different conventions:

* `HTTP::API::Core::Example::GitHub` — page-number pagination over a top-level JSON array, plus GitHub rate-limit metadata
* `HTTP::API::Core::Example::Slack` — cursor pagination using `response_metadata.next_cursor`
* `HTTP::API::Core::Example::Cloudflare` — page-number pagination using `result_info.total_pages`
* `HTTP::API::Core::Example::Jira` — offset pagination and HTTP Basic authentication for Jira Server / Data Center search

See [docs/REAL_API_EXAMPLES.md](docs/REAL_API_EXAMPLES.md).

These are integration recipes, not official SDKs for those services.

## Features at a glance

### Query parameters

Pass a hash reference instead of building query strings by hand:

```perl
my $response = $api->get('/users',
    query => {
        state => 'active',
        tag   => ['admin', 'staff'],
        after => undef,
    },
);
```

Values are percent-encoded, array references generate repeated keys, undefined values are omitted, and existing query strings and fragments are handled correctly.

### Form request bodies

Use the form helper when an API expects `application/x-www-form-urlencoded` data:

```perl
use HTTP::API::Core::Form qw(form_urlencode);

my $response = $api->post('/token',
    headers => { 'content-type' => 'application/x-www-form-urlencoded' },
    content => form_urlencode({
        grant_type => 'client_credentials',
        scope      => 'read write',
    }),
);
```

The helper uses UTF-8-aware form encoding, deterministic key ordering, and repeated keys for array-reference values. Parameter values may be scalars, array references containing scalars, or `undef`; unsupported nested references are rejected instead of being stringified. `undef` is encoded as an empty form value. Content-Type remains explicit so request policy stays visible at the call site.

### Authentication

Authentication helpers are implemented as `before_request` hooks:

```perl
use HTTP::API::Core::Auth qw(bearer_auth);

my $api = HTTP::API::Core->new(
    base_url => 'https://api.example.com',
    hooks => {
        before_request => bearer_auth($token),
    },
);
```

Bearer tokens, HTTP Basic authentication, API-key headers, and API-key query parameters are supported. OAuth token acquisition and refresh deliberately remain outside the core.

See [docs/AUTHENTICATION.md](docs/AUTHENTICATION.md).

### Shell command

Installing HTTP::API::Core also installs [http-api-core](bin/http-api-core).
Check the installed version with `http-api-core --version`. HTTPS needs
IO::Socket::SSL and Net::SSLeay. Use an already encoded URL
without pagination keys. For authenticated HTTPS requests, supply the full
Authorization header value through HTTP_API_CORE_AUTHORIZATION in the
environment. TLS verification is enabled and redirects are disabled.

```bash
set -o pipefail
http-api-core get "$URL" --paginate offset \
    --offset-param startAt --limit-param maxResults --limit 100 \
    --items issues --total total | jq-lite -Rr 'fromjson | .fields.summary'
```

Each item is one UTF-8 JSON line. Use dotted object paths for nested fields.
Supply --total if the server caps page sizes. Without it, a short page ends
iteration. The default --max-pages is 1000. Exit codes are 0 for success,
1 for runtime failure and 2 for usage errors. Earlier pages can already be
on stdout when a later page fails. Check pipeline status before using output.
Run with --help for the available options.

### Pagination

Next-URL, page-number, cursor, and offset pagination share one iterator interface:

```perl
my $pager = $api->paginate(
    '/users',
    mode  => 'cursor',
    items => 'data.users',
    next  => 'meta.next_cursor',
    query => { limit => 100 },
);

while (my $user = $pager->next) {
    ...
}
```

Extractors may be dotted paths or coderefs. Repeated next URLs or cursors are rejected instead of looping forever.

#### Generic offset pagination

Offset/limit pagination is built in, not tied to a particular service. The same iterator supports APIs using `offset`/`limit`, `startAt`/`maxResults`, or other parameter names.

For example, with an appropriately authenticated Jira Server / Data Center client:

```perl
my $pager = $api->paginate(
    '/rest/api/2/search',
    mode            => 'offset',
    items           => 'issues',
    total           => 'total',
    offset_param    => 'startAt',
    page_size_param => 'maxResults',
    page_size       => 100,
    query           => { jql => 'project = DEMO' },
);

my $issues = $pager->all;
```

The iterator advances the offset by the **actual number of items returned**, not the requested page size. If you request 100 items but the server caps each response at 30, the offsets advance as `0, 30, 60, 90, ...` rather than `0, 100, 200, ...`.

With a `total` extractor, a short page does not prematurely end iteration, and the iterator stops when the next offset reaches the reported total (or an empty page is returned). Without a total, configure `has_more` when available; otherwise a short page can signal completion.

This avoids skipped items caused by server-side page-size caps without requiring a service-specific pagination loop. As with any offset-based API, changes to the underlying result set during iteration may still affect consistency.

See the [Jira integration example](examples/HTTP/API/Core/Example/Jira.pm) and [pagination reference](docs/REFERENCE.md) for more details.

### Retries and rate limits

Retries are intentionally conservative. By default, only `GET`, `HEAD`, `PUT`, `DELETE`, and `OPTIONS` are retried.

Retryable failures include transport errors, HTTP `408`, `425`, `429`, `5xx`, and exhausted-quota `403` responses. Delays use exponential backoff with jitter; `Retry-After` delay-seconds or HTTP-date values take precedence when available.

Responses expose normalized rate-limit metadata:

```perl
my $rate = $response->rate_limit;

say $rate->remaining    if defined $rate->remaining;
say $rate->wait_seconds if $rate->exhausted;
```

### Structured errors

Failures use `HTTP::API::Core::Error` with machine-readable categories:

* `encode`
* `decode`
* `transport`
* `http`
* `hook`

Application code can inspect fields such as `category`, `status`, `retryable`, and `request_id` instead of parsing human-readable messages. For routine logs, `$error->log_summary` avoids emitting raw URLs, diagnostics, headers, or bodies that may contain credentials.

For incident investigation, `$error->diagnostic` returns safe metadata, including available retry history and pagination position. `attempts`, `retry_history` and `pagination_context` expose structured metadata. Explicitly opt in to potentially sensitive details only in protected logs:

```perl
warn $error->diagnostic(include_url => 1, include_body => 1,
    include_request_id => 1, max_body => 4096), "\n";
```

The history retains at most 20 failed attempts. Body limits apply before control-character escaping. URLs and bodies may contain credentials or private data.

See [docs/ERRORS.md](docs/ERRORS.md).

### Hooks and observability

Client-level and per-request hooks let you add authentication, logging, metrics, tracing, or other cross-cutting behavior without subclassing.

Responses expose transport elapsed time and common request IDs:

```perl
say $response->elapsed;
say $response->request_id if defined $response->request_id;
```

### Idempotency

Supply an idempotency key without assuming a service-specific header:

```perl
my $response = $api->post(
    '/payments',
    json => { amount => 1000 },
    idempotency => {
        key    => $key,
        header => 'Idempotency-Key',
    },
);
```

The core does not generate keys automatically or make unsafe methods retryable implicitly.

See [docs/IDEMPOTENCY.md](docs/IDEMPOTENCY.md).

### Transport adapters

Use the `transport` option to integrate another HTTP implementation:

```perl
my $api = HTTP::API::Core->new(
    base_url  => 'https://api.example.com',
    transport => My::Transport->new(...),
);
```

Adapters can be coderefs or objects with a `request` method. Transport exceptions and malformed results become structured `transport` errors.

See [docs/TRANSPORT.md](docs/TRANSPORT.md).

## Detailed reference

For the complete behavioral notes and examples—including hooks, observability, rate-limit semantics, all pagination modes, retry policy, response handling, errors, idempotency, and transport adapters—see [docs/REFERENCE.md](docs/REFERENCE.md).

## Response API

Response handling is explicit and predictable:

```perl
$response->status;
$response->headers;
$response->header('content-type');
$response->content;
$response->text;
$response->content_type;
$response->is_json;
$response->json;
```

See [docs/RESPONSE.md](docs/RESPONSE.md).

## Scope and project direction

`HTTP::API::Core` aims to stay small, predictable, dependency-light, transport-independent, and safe for production use.

Service-specific SDK behavior, complete OAuth flows, OpenAPI generation, GraphQL-specific clients, WebSockets, HTTP server functionality, and async runtime concerns intentionally remain outside the core.

See [DESIGN.md](DESIGN.md) for the full project direction and criteria for 1.0.

## License

Same terms as Perl itself.
