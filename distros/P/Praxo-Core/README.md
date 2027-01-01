# PRAXO-CORE Perl Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed AI agent framework. This distribution
is its native Perl Core: an agent loop with tool registration and dispatch,
policy hooks, human-in-the-loop interrupt decisions, typed events, memory,
checkpoints, context budgets, middleware, OTel and Harmovela sinks, MCP,
retriever and synchronous delegation seams, JSON Schema validation, and plugin
manifest parsing.

It is not an HTTP user agent, web crawler, or hosted AI agent service. HTTP is
used by optional adapters to communicate with model providers and external
services.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Perl, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Features

- A native Perl agent loop with tool registration and dispatch.
- Policy hooks, tool scope, HITL decisions, events, memory, context budgets,
  middleware, checkpoints, JSON Schema, and plugin manifests.
- OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming.
- MCP, OpenTelemetry, Harmovela, retriever, and synchronous delegation seams.
- An API snapshot and a dependency-free test runner.
- MIT-licensed and Perl core modules only.

## Limits

- Core is an execution framework, not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Checkpoints are recovery hints, not transactions. Core does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Provider credentials, authentication, retries, and durable state remain
  application-owned. Provider HTTP responses are limited to 16 MiB, streams to
  64 MiB, and error diagnostics to 512 characters.
- Go remains the reference implementation; full Go feature parity is not
  claimed.
- JSON Schema patterns enforce the `praxo-re2-portable-v1` subset with
  structural backtracking guards; invalid or unsupported patterns produce a
  validation error.

The normative contract is [`spec/`](../../spec/README.md); Go remains the
reference implementation.

## Package

- `SPEC_VERSION`: `0.5.0`
- Core version: `0.23.1`
- Tier: core
- License: MIT
- Dependencies: Perl core modules only (`JSON::PP`, `File::Spec`, `Cwd`)

## Get started

Install the published package:

```bash
cpanm Praxo::Core
cpanm Praxo::Core
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [Perl documentation](https://axisvela.github.io/praxo-core/languages/perl/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/perl/examples`](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/identity-policy) |
| Require human approval | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/hitl) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/service) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/event-sink) |
| Run the representative chain | [representative-chain](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/representative-chain) |
| Apply governed delegation | [advanced-delegation](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples/advanced-delegation) |

## Scope

The Core implements all eleven vector groups: toolcall, JSON Schema, plugin,
memory, event, stream, checkpoint, policy, context, middleware, and the agent
loop. It also implements human-in-the-loop interrupt decisions, and includes a
public API snapshot and a dependency-free test runner.

The distribution root package is `Praxo::Core`; `Praxo::Agent` and the other
modules remain available.

## Build and test

```bash
perl language/perl/conformance/run.pl
perl language/perl/api-snapshot.pl --check
perl language/perl/tests/run.pl
python language/perl/tests/run_spec04.py
python language/perl/tests/run_spec04_mcp.py
python language/perl/tests/run_spec04_artifact_consumer.py
```

## Native execution contract 0.4.0

Source `0.22.0` is released at `perl/v0.23.1`; CPAN publishes
`Praxo-Core` `0.21.0`. Use `Praxo::Candidate::Options` and
`Praxo::Candidate::Runner->new($options)->run($session, $prompt)` for governed
Agent runs; `Praxo::Agent` remains the permissive compatibility entry.
Approval callback mutation rejects; explicit HITL edits are separately authorized.

`Praxo::Contract04::Config::load($json_bytes, $bindings, $host_options)` requires
exact `contractVersion: "0.4.0"` and returns an Assembly. Its `run`, `report`,
`revision`, `release` and `cleanup_errors` methods pin active runs and clean up
owned resources once. Call `release` explicitly; borrowed resources are never
closed. `validate($bytes, $host_options)` returns structured diagnostic records.
The legacy `Praxo::Experimental::PortableConfig::load` accepts only `0.3.0`.

Host bindings are callbacks named `model(adapter, model)`, `tool(name, binding)`,
`policy(binding)`, `supports_capability(id)`, `supports_extension(id)`,
`plan_extension(id, config)` and `extension(id, config)`. A supported extension's
optional plan must validate without effects. `mcp_server(id, binding)` returns
`undef` only for absence, or a hash with exact `id`, `binding`, `capabilities`,
`owned`, `open` and `close`. The zero-argument `open` returns the lease resource;
`close(resource)` must honor the host's bounded cleanup contract. Present
mismatches reject even when optional. All dependencies and extension plans
preflight before opening leases or activating extensions. Discovered tools still
need explicit declared bindings and frozen scope. Host options include
`allow_no_policy`, `max_steps_ceiling` and `cleanup_timeout` (seconds, default 2).

```perl
use Praxo::Contract04::Config ();
my $definition = '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",'
    . '"agent":{"model":{"adapter":"fixture","model":"fixture"},'
    . '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}';
my $assembly = Praxo::Contract04::Config::load($definition,
    {model => sub { Praxo::Agent::StaticModel->new('hello') }},
    {allow_no_policy => 1});
print $assembly->run(Praxo::Models::session(id => 'configured'), 'go')->{output};
$assembly->release;
```

`Praxo::Contract04::Delegation->new($root, \@parent_policies, $registry)`
accepts a trusted root with explicit `maxDepth`, integer `limits` for
`childRuns`/`modelCalls`/`toolCalls`, and `tools`/`delegable`/`ceiling` arrays.
Registry identities freeze at construction. `root` returns an opaque parent
handle; `launch($parent, {tools => [...]}, $optional_child_policy)` returns an
`outcome` and, on admission, a child `handle`. Untrusted JSON cannot name a parent
or reset policy, depth or ledger. `run_agent($handle, $options, $session, $prompt)`
runs a real governed child; `run_next($options_factory, $session, $prompt)` drains
one admitted task from the bounded queue. `cancel($handle)` cascades without
refund of admission or started operations. `task` and `snapshot` return copies.
`reserve($handle, $unit, $tool, $optional_id)`, `dispatch($id)`, `release($id)`
and `call($handle, $unit, $tool)` expose the same atomic reservation boundaries.

No legacy ungoverned `SubagentManager` public symbol is exposed; the synchronous
`subagent_run` helper seam remains as documented, and governed delegation is
available through `Praxo::Contract04::Delegation`.

Delegation requires Perl ithreads and `threads::shared`. Concurrent admissions
share a locked root ledger; Agent workers drain synchronously and tool batches
remain sequential. Policies unavailable in a worker interpreter fail closed.
Only Windows Perl 5.40.3 was exercised locally; Linux/macOS, non-ithreads builds
and live services are unverified. MCP tests use host-supplied stdio framing and
the existing native HTTP transport against real local fake servers.

## Quickstart

```perl
use lib 'language/perl/lib';
use Praxo::Models ();
use Praxo::Agent ();

my $model = Praxo::Agent::StaticModel->new('hello');
my $options = Praxo::Agent::AgentOptions->new($model);
my $result = Praxo::Agent::run_agent(
    $options,
    Praxo::Models::session(id => 'demo'),
    'hello',
);
print $result->{output};
```

Tools register on the options object:

```perl
use Praxo::Agent ();

my $registry = Praxo::Agent::ToolRegistry->new;
$registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo arguments', sub {
    return $_[0];
}));

my $options = Praxo::Agent::AgentOptions->new($model);
$options->{tools} = $registry;
$options->{max_steps} = 8;
```

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Perl.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [community-governance](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/community-governance) | Fixed synthetic issues produce four classified items and a review-only reviewer request. No GitHub API, closure or impersonation. |
| [compliance-tracking](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/compliance-tracking) | Fixed policy versions yield two changed sections and a duplicate removal; Core drafts review-only remediation. No filing, audit conclusion or live source. |
| [localization-draft](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/localization-draft) | Fixed market rules produce a review-only localized text draft. No translation engine, CMS or publication. |
| [log-triage](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/log-triage) | A small operations tutorial using the native Perl Core. The Agent has one fixed tool, `summarize_log`, which reads the tutorial's own log fixture and returns severity counts. Th... |
| [news-factcheck](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/news-factcheck) | A bounded first slice of MD-02, not a truth-verification service. It compares fixed source excerpts for one synthetic article, cites a contradiction and drafts a review-only fac... |

Index: [language/perl/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [compliance-tracking-review](https://github.com/axisvela/praxo-core/tree/main/language/perl/application/compliance-tracking-review) | Perl compliance tracking review; review-only with fixed fixtures and zero effectful actions. |

Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## OpenAI-Compatible Model

```perl
use Praxo::Adapters::OpenAICompatible ();

my $model = Praxo::Adapters::OpenAICompatible->new(
    base_url => 'https://api.openai.com/v1',
    model => 'gpt-4o-mini',
    api_key => $ENV{PRAXO_API_KEY},
);
my $options = Praxo::Agent::AgentOptions->new($model);
```

The adapter uses `POST /chat/completions`, maps tool calls and usage, and
passes `tool_choice`, `response_format`, and `temperature` through. It uses core
`HTTP::Tiny` and `JSON::PP`; no provider SDK is required. `generate_stream` sets
`stream: true`, parses SSE, reassembles content, fragmented tool calls, usage,
and `finish_reason`, and calls the delta callback. Inject `stream_transport`
returning raw SSE text; set `on_delta` in the agent options to use it.

## Anthropic and Gemini Models\n\n`Praxo::Adapters::Anthropic` supports `generate_stream` with Anthropic SSE\nreassembly; `Gemini` supports `generate_stream` with Gemini SSE reassembly.

```perl
use Praxo::Adapters::Anthropic ();
use Praxo::Adapters::Gemini ();

my $claude = Praxo::Adapters::Anthropic->new(
    model => 'claude-sonnet-4-5',
    api_key => $ENV{ANTHROPIC_API_KEY},
);
my $gemini = Praxo::Adapters::Gemini->new(
    model => 'gemini-2.5-pro',
    api_key => $ENV{GEMINI_API_KEY},
);
```

Both adapters accept a `transport` callback for deterministic tests and use
core `HTTP::Tiny` otherwise.

## MCP Client

Praxo::Adapters::MCP implements MCP initialize, paginated tool listing, and
tool calls over an injected transport callback.

## Harmovela Event Sink

`Praxo::Adapters::Harmovela` posts each event to `{base_url}/events`.

```perl
use Praxo::Adapters::Harmovela ();

my $sink = Praxo::Adapters::Harmovela->new(
    base_url => 'http://127.0.0.1:8790/aep/api',
);
$options->{events} = $sink;
```

A 2xx status is success; other statuses raise `HARMOVELA_HTTP` with the status
and a bounded body. Inject `transport` (and `clock`) to test without a network.
The sink adds no authentication, retries, buffering, ordering, or exactly-once
delivery. Use HTTPS and filter sensitive event data first.

## Layout

- `lib/Praxo/` package source.
- `conformance/run.pl` vector runner.
- `api-snapshot.pl` and `api/` public API snapshot.
- `tests/run.pl` test suite.

## Release

Tag shape: `perl/v0.23.1`. The source targets `SPEC_VERSION` `0.5.0` and is published on CPAN. CPAN
publication uses `.github/workflows/release-perl.yml`; see
[PUBLISHING.md](PUBLISHING.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/perl/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/perl/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/perl/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/perl/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/perl/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [CPAN (MetaCPAN index)](https://metacpan.org/dist/Praxo-Core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-perl) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- X: <https://x.com/axisvela>
- Weibo: <https://weibo.com/u/1936025761>
- LinkedIn: <https://www.linkedin.com/company/axisvela/>
- Facebook: <https://www.facebook.com/profile.php?id=61596905732406>
- YouTube: <https://www.youtube.com/@axisvela>
- Discord: <https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions: <https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues: <https://github.com/axisvela/praxo-core/issues>
- Documentation: <https://axisvela.github.io/praxo-core/>
- Architect: <https://axisvela.architect.pub>

