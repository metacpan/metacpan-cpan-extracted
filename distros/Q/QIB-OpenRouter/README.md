# QIB::OpenRouter

A synchronous Perl client for OpenRouter. It supports Chat Completions, the
Responses API, callback-based streaming, model and provider discovery,
generation lookups, and zero-data-retention (ZDR) routing.

```perl
use QIB::OpenRouter;

my $router = QIB::OpenRouter->new(zdr => 1);  # Uses OPENROUTER_API_KEY
my $page = $router->models->list(zdr => 1, limit => 20);
for my $model (@{ $page->{result}{data} }) {
    printf "%s: %s context tokens, %s USD/input token\n",
        $model->{id}, $model->{context_length} // 'unknown',
        $model->{pricing}{prompt} // 'unknown';
}
my $next = $page->{next} ? $page->{next}->() : undef;

my $result = $router->chat->send(
    model    => 'openai/gpt-4o-mini',
    messages => [{ role => 'user', content => 'Explain SSE in one sentence.' }],
);
print $result->{choices}[0]{message}{content}, "\n";
print 'Reported spend: $', $router->total_cost_usd(), "\n";
```

- Use `chat->send(..., on_event => sub { my ($event) = @_; ... })` or
  `responses->send(...)` with the same callback option to stream. The call
  blocks until completion, passes each decoded event to the callback, and
  returns the final available `id`, `model`, and `usage` metadata.
- `models->get(author => ..., slug => ...)`, `models->count(...)`,
  `models->list_for_user(...)`, `providers->list()`,
  `endpoints->list(author => ..., slug => ...)`, and
  `endpoints->list_zdr_endpoints()` expose the corresponding discovery routes.
  Both paginated methods return `{ result, next }`; `next` is a callback or
  `undef`. The flat `list_models` and `list_user_models` return the raw page.
- `zdr => 1` on the client forces `provider.zdr` to JSON `true` for chat and
  Responses requests, even if a request sets it to false. Use `zdr => 1` as a
  model-list filter separately. Routing eligibility is determined by OpenRouter.
- `total_cost_usd` sums server-reported `usage.cost` from completed calls on
  this client; `costed_requests` counts calls that reported a cost. Calls with
  missing cost are excluded, and a reported zero counts. For reconciliation,
  `generations->get_generation(id => ...)` returns `data.total_cost` when
  available without adding it to the running total.
- `api_key` accepts a string or a callback; the default is the environment
  variable. Attribution can be set with `http_referer`, `x_open_router_title`,
  and `x_open_router_categories` (or their `OPENROUTER_*` environment variables).
  Requests accept `http_headers` for additional headers. Transport options are
  `server_url`, `timeout_ms`, `max_retries` (default 2 for GET 5xx), and `client`
  (an object implementing `HTTP::Tiny`'s `request` interface).
- Other endpoints can be called with `request('GET', '/path', query => {...})`
  or `request('POST', '/path', body => {...})`. This low-level method takes wire
  values and leaves operation-specific policy and accounting to the caller.
  HTTP failures throw `QIB::OpenRouter::Error` with `status` and `payload`.

The distribution requires no compiler. The default HTTPS transport uses
`HTTP::Tiny` and needs a working system Perl TLS setup (`IO::Socket::SSL`,
`Net::SSLeay`, and trusted CA certificates). You can also supply a compatible
transport. The client accepts and returns Perl hashes and arrays; use
`JSON::PP::true` / `JSON::PP::false` for arbitrary API fields that require JSON
booleans.

```sh
perl Makefile.PL
make test
make install
```
