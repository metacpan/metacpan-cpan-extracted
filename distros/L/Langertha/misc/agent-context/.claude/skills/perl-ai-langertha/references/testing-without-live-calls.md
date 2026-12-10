# Testing against Langertha without live calls

Read this when a test (or a demo, a dry run) needs an LLM that answers without network, key
or model. Everything below ships in `lib/` of Langertha 0.504 and later, so it is installed
wherever Langertha is. Core's own `t/lib/Test/*` helpers (`MockAsyncHTTP`, `FixtureHTTP`,
`LocalHTTPDaemon`, `MockMCP`, …) and its `t/data/` captures are **not** installed: copy what
you need into your own `t/lib/`, never `use` them from a core checkout. `_async_http` is private.

## `Langertha::Engine::Virtual` (alias `Mock`)

```perl
use Langertha::Engine::Virtual;
use Langertha::Virtual::Rules qw( answer tool tools after error );   # nothing exported by default

my $engine = Langertha::Engine::Virtual->new(
    langfuse_enabled => 0,                    # else LANGFUSE_* env keys can still send traces
    rules => [                                # TRIGGER => REACTION, first match wins
        'Hello'                  => answer( 'Hi there!', usage => { prompt_tokens => 3, completion_tokens => 2 } ),
        qr/\AWeather in (\w+)\z/ => sub { my ( $req, $city ) = @_; tool( get_weather => { city => $city } ) },
        after('get_weather')     => sub { answer( 'It is '.$_[0]{tool_results}[0]{content} ) },
        'Busy'                   => error( 429, 'Rate limit reached' ),
    ],
    fallback => answer('dunno'),              # without one, an unmatched request fails (below)
);
```

- `Langertha->new_engine( Mock => ... )` / `Langertha::Engine::Mock` is the same engine as a
  thin subclass, for code that picks its engine by name; `ref` and error texts then say
  `Langertha::Engine::Mock`.
- Above the transport it is the real OpenAI dialect: requests are built by
  `OpenAICompatible`, replies parsed into `Langertha::Response`; `chat_f`, streaming,
  `chat_with_tools_f` and `Langertha::Chat` plugins run unchanged. `_f` futures come back
  already complete; `async_loop` is `undef`.
- It claims `chat`, `tools_native`, the `tool_choice_*` flags, `parallel_tool_use`,
  `streaming`, `stream_usage`, `system_prompt`, `response_size` — no embedding,
  transcription or images, and no `response_format`: a `response_format` goes into the
  request unchanged (visible in `requests`), the reply is your answer text, there is no
  synthetic `ToolCall`. Rewrite-matrix claims need the real engine class (last section).

**Triggers.** A string matches the last message's text exactly, only when that message is a
user message; a `Regexp` likewise, and its captures go to a sub reaction — as **strings**:
numify them (`0+$x`) for an MCP tool whose schema says `number`, or `MCP::Server` rejects the
call with `-32602 Invalid arguments`. A sub trigger is a predicate on the request, checked for
every request. `after('name')` / `after()` / `after( tool => qr/…/, result => qr/…/ )` matches
when the conversation ends in a tool result — a prompt rule does not fire again on the tool
loop's second turn. `after` clashes with Moose's modifier: import it into a test script, not
a Moose class, or call `Langertha::Virtual::Rules::after(...)`.

**Reactions.** `answer($text)`, `tool( $name => \%args )`, `tools( [ [ $name => \%args ], ... ] )`,
`error( $status, $message )` (400–599), a plain string (= answer),
`{ answer => …, tool_calls => [ [ $name, \%args ] ] }` for text plus calls, or a sub
`->( $request, @captures )` returning one of these. `answer`, `tool` and `tools` take `usage => \%usage` after their
arguments (a hash reaction takes a `usage` key); `error` takes none.
Malformed rules croak at construction. Tool calls get ids `call_virtual_1`, … and
`finish_reason` `tool_calls`.

**The request** a sub sees: `text` (last message if it is a user message, else `undef`),
`last_user_text`, `tool_results` (`[ { id, name, content } ]` at the end of the
conversation), `messages`, `tools` (OpenAI format), `model`, `number` (from 1), `body` (the
decoded request).

**Errors are loud.** `error( 429, 'x' )` → `simple_chat` croaks and the `_f` future fails
with `Langertha::Engine::Virtual request failed: 429 Too Many Requests - x`. No matching rule
and no fallback → `500 No Reaction - no rule matches and no fallback is set (request N, last
message: …)`; a sub reaction that dies → `500 Reaction Failed`.

**Record** (read, in order): `$engine->requests` (every request as the rules saw it, failed
ones too), `->calls` (`[ $name, \%args ]` per emitted call), `->results` (each tool result
the loop handed back, `{ tool_call => …, result => \%mcp_result }`).

**Script mode** instead of rules — one reaction per request, in order, then `fallback` or
`500 No Reaction - the script has run out …`:
`Langertha::Engine::Virtual->new( script => [ tool( ls => {} ), 'Done.' ] )`.

**Rules file** — `rules_file => 't/data/rules.yml'` with the keys `rules` (text → reaction),
`after` (tool name → reaction), `fallback`, `script`, nothing else:

```yaml
rules:
  Hello: { answer: Hi there! }
  Write a note.:
    tool_calls:
      - [ write_file, { path: notes/a.txt, content: "hello\n" } ]
after:
  write_file: { answer: Done. }
fallback: { answer: done }
```

YAML holds no subs or `Regexp`s; quote keys YAML reads as bool/null/number (`true`, `~`,
`1.0`); entries apply in alphabetical key order, not file order. A key the file sets cannot
also go to the constructor.

**Presets** — `->preset('echo')` answers with the last user text;
`->preset( files => mcp_servers => [$mcp] )` drives `read_file` / `write_file` / `bash` from
`Read the file PATH`, `Write the file PATH: CONTENT`, `Run the command COMMAND`.

**Usage and streaming** — no `usage` block unless a reaction or `default_usage` (a HashRef,
or `sub { my ( $request, $reaction ) = @_; … }`) gives one. `stream_chunk_size` (default 8)
cuts text and tool-call arguments into events; `chat_stream_realtime_f` yields the same text
and `ToolCall`s as the plain reply, the usage in the last chunk. All events arrive after the
reply is complete: time to first token means nothing here.

**Hangs and timeouts** are not a reaction. Over HTTP use the server's `delay`; in-process,
subclass the engine and return a future that never resolves (`around chat_f`).

## `Langertha::Virtual::Server` — a URL for programs that take an upstream

Serves a Virtual engine on `127.0.0.1`, OpenAI dialect only: `POST /v1/chat/completions`
(streaming included), `GET /v1/models`; no `/v1/messages`.

```perl
# in your IO::Async loop — the client must be async too (a sync call would deadlock)
my $server = Langertha::Virtual::Server->new( engine => $engine, loop => $loop )->start;
my $client = Langertha::Engine::OpenAI->new( url => $server->url, api_key => 'x' );
my $text   = $loop->await( $client->simple_chat_f('Hello') )->get;   # $engine->requests fills
$server->stop;

# in its own process — the child works on its own engine copy, read it through debug
my ( $pid, $url ) = Langertha::Virtual::Server->spawn( engine => $engine, debug => 1 );
# GET <url without /v1>/_virtual/requests → { requests => [...], calls => [...] }
Langertha::Virtual::Server->reap($pid);
```

An `error` reaction becomes that HTTP status with an OpenAI-style error body. `port` (default
`0` = a free one), `delay` (seconds before each chat answer).

## Wire level of a real engine, still offline

Any engine builds its request without sending it and parses a response you hand it:
`$engine->chat(@messages)` returns the unsent `HTTP::Request` (decode `->content` and
compare), `$engine->chat_response($http_response)` returns the `Langertha::Response`. Prefer
verbatim captures of a real reply over hand-written bodies — hand-written ones drift toward
what the code expects.
