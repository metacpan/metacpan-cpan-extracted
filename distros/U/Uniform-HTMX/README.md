# Uniform::HTMX

Uniform::HTMX is a Perl library for working with [htmx](https://htmx.org/).
It reads htmx request headers and prepares htmx response headers without
tying your code to a particular web framework.

Use it to keep htmx-related code the same when you move between frameworks.
It does not serve HTTP requests, render HTML, or send responses on its own.

## Installation

Install from CPAN:

```sh
cpanm Uniform::HTMX
```

Or build from a source checkout or CPAN archive:

```sh
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

The distribution declares Perl 5.10 or newer as its minimum Perl version.
Its main dependencies are Uniform::Utils and JSON::MaybeXS.

## Quick example

The easiest way to connect Uniform::HTMX to a web framework is with
`driver()`. Give it two functions:

- `extract` reads the incoming headers and returns a flat list of names and values.
- `apply` sends the prepared headers back through your framework.

This example uses a simple hash to stand in for a framework request and
response, so you can try it without a web server.

```perl
use strict;
use warnings;
use Uniform::HTMX;

my $driver = Uniform::HTMX->driver(
    extract => sub {
        my ($request) = @_;
        return %{ $request->{headers} };
    },
    apply => sub {
        my ($self, $request, $headers) = @_;
        $request->{response_headers} = { %$headers };
    },
);

my $request = {
    headers => { 'HX-Request' => 'true' },
};

my $htmx = $driver->($request);

if ($htmx->is_htmx) {
    $htmx->res_retarget('#message');
    $htmx->res_trigger('saved');
    $htmx->apply;
}

print $request->{response_headers}{'HX-Trigger'}, "\n";
```

This prints `saved`. In a real application, your `apply` function would
set these headers on the actual HTTP response.

## Reading requests

| Method | What it tells you |
| --- | --- |
| `is_htmx` | Whether the request has a true HX-Request header. |
| `is_boosted` | Whether the request was boosted by htmx. |
| `is_history_restore` | Whether htmx is restoring browser history. |
| `current_url` | The browser URL sent with the request. |
| `prompt` | The answer to an htmx prompt. |
| `target` | The target element named in the request. |
| `trigger_id` | The triggering element ID. |
| `trigger_name` | The triggering element name. |

Missing optional headers usually return `undef`. Request headers are
matched without regard to letter case. Remember that request headers come
from the client: they are not proof of identity or permission.

## Preparing responses

| Method | What it does |
| --- | --- |
| `res_retarget` | Changes the target element. |
| `res_reswap` | Changes how HTML is swapped into the page. |
| `res_reselect` | Selects part of the returned HTML. |
| `res_location` | Requests client-side navigation. |
| `res_push_url` | Adds a browser history entry or disables it. |
| `res_replace_url` | Replaces the current browser history URL or disables it. |
| `res_redirect` | Requests a full browser redirect. |
| `res_refresh` | Requests a page refresh. |
| `res_trigger` | Sends an event to the browser. |
| `res_trigger_after_swap` | Sends an event after the HTML swap. |
| `res_trigger_after_settle` | Sends an event after the page settles. |

Response methods can be chained. Event methods also accept optional
data that is encoded as JSON. Call your driver's `apply()` method to
copy the prepared headers to your framework's response.

## Framework integrations

For a reusable integration, you can create a named subclass of
Uniform::HTMX instead of using `driver()`. The module provides hooks
for header storage, normalization, and JSON encoding and decoding.

See the full module documentation for the supported extension points:

```sh
perldoc Uniform::HTMX
```

See also [Uniform::HTMX::PSGI](https://metacpan.org/pod/Uniform::HTMX::PSGI)
and [Uniform::HTMX::Mojolicious](https://metacpan.org/pod/Uniform::HTMX::Mojolicious).

## Help and development

- [Source code](https://github.com/haxmeister/perl-Uniform-HTMX)
- [Bug reports](https://github.com/haxmeister/perl-Uniform-HTMX/issues)
- [Contributing](CONTRIBUTING.md)
- [Security reports](SECURITY.md)

Uniform::HTMX is licensed under the MIT License. See [LICENSE](LICENSE).
