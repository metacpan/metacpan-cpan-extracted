# Perl Core Release Notes

## Unreleased

## 0.23.1 - 2027-01-01

Source tag `perl/v0.23.1`.

- Resolve SPEC 0.5.0 correlation fixtures from `PRAXO_SPEC_ROOT` with repository-relative fallbacks, skip cleanly when unavailable, and pass the source tree to packaged archive validation so CPAN consumer tests exercise repository fixtures.

- Add lifecycle-v1 observer hooks and OTLP lifecycle adapter with bounded explicit export; preserve correlation object identity and fix legacy timeout/error propagation. Lifecycle tests run in the normal suite.

## 0.23.0 - 2026-12-31

Source tag `perl/v0.23.0`.

- Add native SPEC `0.5.0` execution-correlation profile support to
  `Praxo::ExecutionCorrelation` with helpers `Praxo::Correlation::Model`,
  `Praxo::Correlation::Transitions`, `Praxo::Correlation::Propagation`, and
  `Praxo::Correlation::Mapping`: snapshot/ref/causal validation and untrusted
  handling, run/action/attempt/retry/resume/link/ref/context/project
  transitions, strict W3C trace/observation codecs, envelope/worker/MCP
  `_meta` codecs and adoption, product mappings, and
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add native Perl runner tests consuming all 56 hand vectors and COR-01..24 in
  `tests/correlation_profile.pl`, `tests/correlation_cor.pl`, and
  `tests/correlation_cor_extra.pl`; update `MANIFEST` for the new modules.
- Published API snapshot `api/0.22.0.txt` is intentionally left unchanged until
  the next version bump. New exported symbols recorded for that bump:
  - `Praxo::ExecutionCorrelation`: `spec_version`, `invalid_code`,
    `conflict_code`, `propagation_kind`, `propagation_version`, `mcp_meta_key`,
    `ref_types`, `causal_edges`, `product_types`, `canonical_json`,
    `error_code`, `validate_id`, `validate_ref`, `project_ref`, `validate_link`,
    `validate_snapshot`, `validate_snapshot_untrusted`, `validate_traceparent`,
    `format_traceparent`, `validate_tracestate`, `encode_observation`,
    `decode_observation`, `encode_envelope`, `decode_envelope`, `encode_worker`,
    `decode_worker`, `encode_mcp_meta`, `decode_mcp_meta`, `adopt_context`,
    `adopt_worker_context`, `adopt_mcp_context`, `start_run`, `start_action`,
    `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`,
    `add_domain_ref`, `resolve_context`, `project`, `map_ref`,
    `map_nomivela_evidence`, `map_eidovela_context`, `map_symbivela_record`,
    `map_rheovela_record`, `map_aegivela_record`, `map_harmovela_envelope`,
    `map_ontovela_assertion`, `map_ontovela_effect`, `map_kelivela_record`.
  - `Praxo::Correlation::Model`: `spec_version`, `invalid_code`,
    `conflict_code`, `propagation_kind`, `propagation_version`, `mcp_meta_key`,
    `ref_types`, `causal_edges`, `ref_fields`, `ref_field_types`,
    `snapshot_fields`, `snapshot_string_fields`, `max_snapshot_bytes`,
    `max_envelope_bytes`, `max_domain_refs`, `max_causal_links`,
    `max_worker_domain_refs`, `max_propagation_links`, `max_tracestate_bytes`,
    `max_tracestate_members`, `own_run_source`, `effect_certainties`,
    `world_state_kinds`, `world_basis_statuses`, `real_basis_kinds`, `invalid`,
    `conflict`, `has_control`, `is_trimmed`, `is_object`, `is_bool`,
    `bool_value`, `valid_id`, `valid_session_id`, `validate_ref`, `project_ref`,
    `validate_link`, `ref_key`, `key_string`, `link_key`, `validate_snapshot`,
    `deep_copy`, `canonical_json`, `wire_bytes`, `byte_len`.
  - `Praxo::Correlation::Transitions`: `start_run`, `start_action`,
    `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`,
    `add_domain_ref`, `resolve_context`, `project`.
  - `Praxo::Correlation::Propagation`: `validate_traceparent`,
    `format_traceparent`, `validate_tracestate`, `encode_observation`,
    `decode_observation`, `encode_envelope`, `decode_envelope`, `encode_worker`,
    `decode_worker`, `encode_mcp_meta`, `decode_mcp_meta`, `adopt_context`,
    `adopt_worker_context`, `adopt_mcp_context`.
  - `Praxo::Correlation::Mapping`: `product_types`, `map_ref`,
    `map_nomivela_evidence`, `map_eidovela_context`, `map_symbivela_record`,
    `map_rheovela_record`, `map_aegivela_record`, `map_harmovela_envelope`,
    `map_ontovela_assertion`, `map_ontovela_effect`, `map_kelivela_record`.

## 0.22.0 - 2026-12-28

Source tag `perl/v0.22.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and strictly validate policy decisions before tool effects.
- Defer governed cancellation settlement until runner exit and suppress late
  canceled results; use bounded waits and close.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `perl/v0.21.0`.

- Staged source release, not a CPAN publication. `SPEC_VERSION` advances to
  `0.4.0`; CPAN remains at the previously published `0.20.0` until release.
- Governance: public `Praxo::Candidate::Runner::run` rejects approval callback
  mutation, reauthorizes explicit HITL edits and preserves final-call history.
- Native configuration: `Praxo::Contract04::Config::validate` and `load` return
  a revision-pinned `Praxo::Contract04::Assembly` with `run`, `report`,
  `revision`, `release` and `cleanup_errors`. Strict JSON preserves numeric token
  kinds, rejects duplicate keys and nested non-finite values, and preflights
  capabilities, extensions and host-bound MCP identity before activation.
- Intentional changes: optional-but-present MCP mismatches reject; only absent
  optional bindings skip. MCP IDs accept `catalog.v1`. Owned leases close once
  in reverse order on rollback/release, with bounded cleanup; borrowed resources
  remain host-owned. MCP clients notify initialized on transports supporting it.
- `Praxo::Contract04::Delegation` exposes trusted parent handles, atomic shared
  integer budgets, admission-before-queue, reservation/dispatch/release/cancel,
  native-thread-safe admission, `run_next` and real governed `run_agent` children.
  Parent policy chains and frozen host registry identities remain mandatory.
- Migration from `0.3.0`: select the new config entry and exact contract `0.4.0`,
  supply trusted host bindings and explicit scopes; construct delegation roots
  with all three integer budgets, maxDepth, host ceiling and a frozen registry.
  Existing `Praxo::Experimental::PortableConfig::load` remains version-isolated
  to `0.3.0`; generic delegation and permissive Agent paths are not promoted.
  `Praxo::Candidate::TARGET_SPEC_VERSION` retains its historical `0.3.0` value.
- Tests cover 11 common governance vectors (one Go-only seam unsupported),
  40 manifests, 8 configuration cases, 17 delegation traces, real Agent and
  native-thread admission, stdio/loopback HTTP cleanup, and isolated MakeMaker
  installation with omission failure. No live-provider or non-ithreads claim.

## 0.20.0 - 2026-12-23

Source tag `perl/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-22

Source tag `perl/v0.19.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success; add subclass regression.
- Disable automatic HTTP::Tiny redirects for provider, MCP, Harmovela and OTel defaults; add regression checks.
- Bound default HTTP::Tiny response sizes for MCP (64 MiB) and Harmovela/OTel (64 KiB diagnostics).
- Map MCP Streamable HTTP socket timeouts to `MCP_TIMEOUT`; add loopback integration fixtures for default provider, MCP, Harmovela and OTel HTTP transports covering success, redirect refusal and timeout classification.

## 0.18.0 - 2026-12-21

Source tag `perl/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `perl/v0.17.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add run-scoped execution deadlines, bounded memory outcome ledgers recording
  one terminal outcome per run, and local secondary-error retention for cleanup,
  reporting, and ledger failures without replacing the primary result or error.

## 0.16.0 - 2026-12-20

Source tag `perl/v0.16.0`.

## 0.15.0 - 2026-12-19

Source tag `perl/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.14.0 - 2026-12-18

Source tag `perl/v0.14.0`.

- Validate path policy grants, bound provider HTTP responses, encode JSON booleans correctly, and include the HTTP budget module in distribution manifests.

## 0.13.0 - 2026-12-13

Source tag `perl/v0.13.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.12.3 - 2026-12-12

Source tag `perl/v0.12.3`; CPAN publication follows.

- Skip the repository-only portable-config fixture test when the packaged
  consumer has no `spec/proposals` directory; the 0.12.2 tag failed that
  packaged-consumer gate before publication.
- Portable configuration remains the 0.12 feature; no additional API change.

## 0.12.2 - 2026-12-12

Source tag `perl/v0.12.2`; CPAN publication follows.

- Update the candidate version assertion for the 0.12 line; the 0.12.1 tag
  failed the test gate before publication.
- Portable configuration remains the 0.12 feature; no additional API change.

## 0.12.1 - 2026-12-12

Source tag `perl/v0.12.1`; CPAN publication follows.

- Correct `Praxo::Core` `$VERSION` so the release manifest matches the
  distribution version; the 0.12.0 tag failed that gate before publication.
- Portable configuration remains the 0.12 feature; no additional API change.

## 0.12.0 - 2026-12-12

Source tag `perl/v0.12.0`; CPAN publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.11.2 - 2026-12-06

Source tag `perl/v0.11.2`; CPAN publication follows. Patch release: aligns
`Makefile.PL` `VERSION` with the distribution version, which the release gate
checks, on top of the 0.11.1 packaged-consumer fix. Public API and the released
execution contract (`SPEC_VERSION 0.3.0`) are unchanged.

## 0.11.1 - 2026-12-06

Source tag `perl/v0.11.1`; CPAN publication follows. Patch release: the packaged
distribution consumer no longer reads the repository-only `spec/parity/perl.md`
outside a source checkout, so the release archive gate passes. Public API and
the released execution contract (`SPEC_VERSION 0.3.0`) are unchanged.

## 0.11.0 - 2026-12-06

Source tag `perl/v0.11.0`; CPAN publication follows. Released execution contract
**SPEC_VERSION 0.3.0**.

### Added

- Release the former opt-in execution candidate through `Praxo::Candidate`,
  `Praxo::Candidate::Options`, `Praxo::Candidate::Runner`,
  `Praxo::Candidate::Error` and `Praxo::Candidate::Boundary`. Missing Policy
  rejects with `AGENT_POLICY_REQUIRED` unless `allow_no_policy` is set; omitted
  scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit `[]` scope is valid;
  and `all_registered_tools` snapshots registry names at assembly. Both opt-outs
  are independent and do not disable Policy, approval or resource checks.
- Candidate run entry revalidates and copies effective configuration and adds
  final authorized tool-call history rewriting, shared streaming/non-streaming
  model middleware ordering, batch outcome observation, cancellation/terminal
  ordering and first-primary-error precedence.
- `Praxo::Candidate::Error` and `Praxo::Execution` add execution outcome,
  effect certainty (`committed`, `no-effect`, `unknown`) and bounded metric
  labels (`code`, `category`, `operation`). Neither a code nor a cancellation or
  deadline proves zero effects or authorizes retry.
- `language/perl/tests/execution.pl` adds named native EXEC-01 through EXEC-06,
  ERR-03 and OBS-01 tests. `api/0.11.0.txt` is the released API snapshot and now
  includes the promoted candidate and execution symbols.

### Compatibility

- `Praxo::Core::SPEC_VERSION` advances from 0.2.0 to 0.3.0 and the distribution
  advances from 0.10.0 to 0.11.0. The legacy permissive `Praxo::Agent` path is
  unchanged. The conformance runner now selects the active 0.3.0 vector
  directory. See `CANDIDATE.md` for scope and remaining gaps.

## 0.10.0 - 2026-12-04

Source tag `perl/v0.10.0`; CPAN publication follows.

- Include `Praxo::Adapters::Kelivela` and its example in the distribution. No
  shared wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.9.0 - 2026-11-30

Source tag `perl/v0.9.0`.

- Bound MCP HTTP responses and sanitize provider key headers.

## 0.8.1 - 2026-11-27

Source tag `perl/v0.8.1`.

### Changed

- Expand the MetaCPAN README.pod with explicit examples, scenario tutorials,
  reference-application status, and community links. No public API or wire
  change.

## 0.8.0 - 2026-11-26

Source tag `perl/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.1 - 2026-11-21

Source tag `perl/v0.7.1`.

### Changed

- Added a POD README for MetaCPAN and expanded the README with Features and
  Limits. `make dist` now ships `README.pod` instead of `README.md`. No public
  API or wire change.

## 0.7.0 - 2026-11-20

Source tag `perl/v0.7.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.6.2 - 2026-11-18

Source tag `perl/v0.6.2`; CPAN publication follows the release workflow.

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.6.1 - 2026-11-17

Source tag `perl/v0.6.1`.

### Changed

- Clarified the CPAN classification: `Praxo::Core` is an embeddable AI agent
  framework, not an HTTP user agent, web crawler, or hosted agent service.
  Added `NAME` and `DESCRIPTION` POD and updated the Makefile abstract.

## 0.6.0 - 2026-11-15

Source tag `perl/v0.6.0`.

### Added

- Human-in-the-loop interrupt decisions through `interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt` agent options.
- `Praxo::Models::interrupt`, `interrupt_decision`, and the
  `INTERRUPT_APPROVE`/`EDIT`/`REJECT`/`RESPOND` actions. Interrupted calls emit
  `tool.interrupt`, edits are reauthorized before execution, rejects raise
  `AGENT_APPROVAL_DENIED`, responds skip the tool, and invalid decisions raise
  `AGENT_INTERRUPT_DECISION_INVALID`.

## 0.5.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.5.0 - 2026-11-15

Source tag `perl/v0.5.0`.

### Added

- Opt-in `require_policy` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.4.0 - 2026-11-13

Source tag `perl/v0.4.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected transport.
- Retriever document/query/limit seam with `document`, `func_retriever`, and
  `retrieve_documents`.
- Synchronous subagent delegation seam with `subagent_run`.

## 0.3.0 - 2026-11-12

Source tag `perl/v0.3.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
