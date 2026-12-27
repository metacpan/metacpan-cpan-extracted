# Perl Execution Contract 0.3.0

The former opt-in execution candidate was released in distribution 0.11.0.
The staged source is now 0.21.0 with `Praxo::Core::SPEC_VERSION` 0.4.0;
the historical `Praxo::Candidate::TARGET_SPEC_VERSION` stays 0.3.0.
The governed entry point is
`Praxo::Candidate::Options` plus `Praxo::Candidate::Runner`; the legacy
`Praxo::Agent` entry point remains the permissive compatibility path.

## Governed Entry

```perl
use Praxo::Candidate ();
use Praxo::Agent ();
use Praxo::Models ();

my $options = Praxo::Candidate::Options->new(
    Praxo::Agent::StaticModel->new('No tools are available.'),
);
$options->{allow_no_policy} = 1;
$options->{allowed_tools} = [];

my $result = Praxo::Candidate::Runner->new($options)->run(
    Praxo::Models::session(id => 'example'), 'Hello',
);
print $result->{output}, "\n";
```

A missing Policy rejects with `AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `run` entry, before event
sinks, Policy, model calls or tools. An explicit `[]` scope is valid and permits
no tools. `allow_no_policy` and `allow_all_tools` are independent opt-outs and do
not disable an existing Policy, approval, selector, cancellation or resource
limit. `all_registered_tools` snapshots registry names and binds the
corresponding tool instances at assembly. Later same-name replacement does not
change advertised specs or execution, and later names do not widen scope.

## Execution Semantics

- `Praxo::Candidate::Runner` freezes Policy, opt-out, require flags, scope
  names, registry tool instances and advertised specs at construction. Later
  mutation of the source options or registry cannot remove a retained Policy,
  disable a require flag, widen the retained scope or replace bound tools.
- Effective configuration is copied and validated at every run entry.
- Final authorized call ids, names and arguments rewrite the recorded assistant
  tool-call history; results pair by the effective id and the original proposal
  is not mutated.
- Streaming and non-streaming model calls compose the same declared
  `model_middleware` ordering.
- Every started tool outcome in a batch is observed through `on_tool_result`,
  even after an earlier failure, while the first tool error remains primary.
- Accepted pre-commit cancellation prevents completion and emits exactly one
  terminal event. A committed completion is not overwritten.
- The first primary execution error survives secondary cleanup and reporting
  failures. A failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` and
  emits no opposite `run.failed`.
- `Praxo::Candidate::Error` and `Praxo::Execution` expose execution outcome and
  effect certainty as `committed`, `no-effect` or `unknown`. Certainty defaults
  to `unknown`; no code proves zero effects or authorizes retry. Retry requires
  explicitly verified effects plus explicit retry safety.
- Metric labels are bounded to `code`, `category` and `operation`. Correlation
  ids, messages, tool names, URLs, arguments and causes are rejected.

## Verification

```powershell
& D:/dev/msys64/usr/bin/perl.exe language/perl/tests/run.pl
& D:/dev/msys64/usr/bin/perl.exe language/perl/conformance/run.pl
& D:/dev/msys64/usr/bin/perl.exe language/perl/api-snapshot.pl --check
```

`language/perl/tests/execution.pl` adds named native EXEC-01 through EXEC-06,
ERR-03 and OBS-01 tests. `language/perl/tests/candidate.pl` covers GOV-01 through
GOV-05 and ERR-01/ERR-02. The conformance runner selects vectors through the
current release contract. The staged API snapshot is `language/perl/api/0.21.0.txt`.
See README for the separate native configuration and governed-delegation APIs.

## Remaining Gaps

Full exporter privacy for arbitrary application sinks, execution-deadline
integration, remote framework code handling, secondary-error storage beyond
local precedence, live-provider verification and external registry publication
remain incomplete. Referenced models, tools, policies, callbacks and sinks remain
caller-owned service objects; their internal mutable state is not deep-cloned.
Do not infer exactly-once execution, rollback or zero effects from any error code.
