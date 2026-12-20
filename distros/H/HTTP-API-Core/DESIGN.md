# HTTP::API::Core — Project Direction

This document defines the design direction for `HTTP::API::Core`.

Now that the public API has reached 1.0, new features and changes should be evaluated against these principles so that the distribution remains small, predictable, compatible, and useful as a long-lived foundation for Perl API clients.

## Goal

> **HTTP::API::Core is a small, dependency-light foundation for building production-quality HTTP API clients in Perl.**

The module does **not** aim to replace `HTTP::Tiny`, LWP, Mojo, Furl, or other HTTP transports.

Its job is to provide the reusable layer that API client authors repeatedly need on top of HTTP transport.

A typical architecture looks like:

```text
My::GitHub
My::Stripe
My::InternalAPI
      |
      v
HTTP::API::Core
      |
      +-- JSON handling
      +-- query parameters
      +-- structured errors
      +-- retries / backoff / jitter
      +-- rate-limit handling
      +-- pagination
      +-- lifecycle hooks
      +-- authentication helpers
      +-- observability
      +-- idempotency
      |
      v
HTTP transport
```

The desired developer experience is that an API-specific client contains mostly API-specific behavior:

```perl
package My::API;

use parent 'HTTP::API::Core';

sub users {
    my ($self) = @_;

    return $self->get(
        '/users',
        query => { active => 1 },
    );
}
```

Retry policy, JSON handling, pagination, rate limits, errors, and similar infrastructure should not have to be rewritten by every API client.

## Design principles

### Small

Keep the core focused.

A feature belongs in the core when it is broadly useful to HTTP API clients rather than specific to one service or protocol.

Prefer a small composable primitive over a large framework abstraction.

### Boring

Predictable behavior is a feature.

Prefer conventional HTTP semantics and explicit configuration over surprising magic.

Do not automatically perform actions that can change application semantics. For example, unsafe methods must not be retried by default.

### Dependency-light

Avoid dependencies unless they provide substantial value that would be unreasonable or risky to implement locally.

The distribution should remain practical in conservative Perl environments and existing production systems.

### Transport-independent

`HTTP::API::Core` is an API-client layer, not an HTTP stack.

The transport boundary should remain replaceable so callers can use transports such as `HTTP::Tiny`, LWP, Mojo::UserAgent, Furl, or a test transport without rewriting API-specific code.

### Production-oriented

Features should account for real operational failure modes:

* timeouts
* transient transport failures
* safe retries
* exponential backoff and jitter
* rate limits
* pagination
* structured errors
* request IDs and tracing
* observability

Convenience must not come at the expense of safe failure behavior.

### Testable

Network behavior should be testable without real network access.

Policies such as retry, pagination, rate-limit handling, authentication, idempotency, and hooks should have deterministic regression tests.

### Stable

The 1.x public API is intended to remain compatible across minor releases.

Downstream API clients should not need to be rewritten simply because `HTTP::API::Core` receives new features or internal improvements.

Public behavior should be explicitly documented and protected by regression tests.

Internal implementation details remain free to evolve as long as documented public behavior is preserved.

## Responsible dependencies and long-term stewardship

Using a library always creates a dependency. Replacing a service-specific
client such as a Jira SDK with `HTTP::API::Core` does not eliminate that risk;
it transfers responsibility to a different maintainable layer.

Our aim is therefore **not to make other projects depend on us forever**. It is
to make this dependency understandable, sustainable, and replaceable:

* **Understandable:** keep the code small and conventional enough that a new
  maintainer can understand the design without private knowledge from the
  original author.
* **Maintainable by others:** preserve clear public contracts, offline tests,
  contribution guidance, and a documented release process. The project should
  not require its original author to diagnose a failure or prepare a release.
* **Easy to leave:** rely on standard HTTP and JSON semantics, avoid unnecessary
  proprietary abstractions, and keep service-specific behavior outside the
  core. Users should be able to replace the library with another HTTP client
  or direct HTTP requests without rethinking their entire application.
* **Careful with dependencies:** minimize external dependencies, but do not
  reimplement well-established transport, security, or protocol machinery
  merely to claim there are no dependencies. Each dependency should have a
  clear reason to exist.
* **Stable for downstream users:** honor the compatibility policy, document
  behavioral changes, and supply migration paths when an incompatible change
  is unavoidable.

A library is trustworthy not because its author promises to maintain it
forever, but because other people can inspect it, maintain it, and ultimately
replace it when their needs change.

### Learning from other language ecosystems

This direction has parallels with general-purpose HTTP client infrastructure
in other ecosystems, without implying identical features or APIs:

* Ruby [Faraday](https://github.com/lostisland/faraday): separates HTTP
  transport from reusable middleware and client behavior.
* JavaScript/TypeScript [Ky](https://github.com/sindresorhus/ky): adds focused
  client conveniences around the platform's Fetch API.
* Go [Resty](https://github.com/go-resty/resty): offers reusable HTTP/REST
  client capabilities on top of the language's HTTP ecosystem.
* Python [HTTPX](https://github.com/encode/httpx): provides a general-purpose
  HTTP client with explicit transport boundaries.

These projects are useful reference points, not a feature checklist. We should
adopt a pattern only when it improves clarity, correctness, and longevity for
Perl users. Growing to match another library's feature count is not a goal.

## Scope

The core covers reusable API-client infrastructure such as:

* base URLs and request construction
* headers and query parameters
* JSON request/response handling
* timeout configuration
* structured responses and errors
* retry/backoff/jitter policy
* rate-limit metadata and retry integration
* pagination
* lifecycle hooks
* common authentication helpers
* request/response observability
* idempotency support
* a documented transport adapter contract

This list describes the intended responsibility of the core, not a requirement that every possible variation of these features must be implemented.

## Non-goals

The core should **not** become an all-purpose networking framework.

The following are intentionally outside the core unless the project's direction is explicitly reconsidered:

* OpenAPI code generation
* GraphQL-specific clients
* complete OAuth flows or token servers
* WebSocket support
* HTTP server functionality
* an async runtime or framework
* service-specific SDK behavior

These may be implemented by separate distributions built on top of `HTTP::API::Core` where appropriate.

## What 1.0 established

The 1.0 release established the main API-client foundation and the public interfaces that future 1.x releases should preserve.

The foundation includes:

* HTTP request handling
* JSON request and response handling
* timeout configuration
* structured errors
* retry policy
* exponential backoff and jitter
* pagination
* normalized rate-limit handling
* lifecycle hooks
* first-class query parameters
* common authentication helpers
* request timing and request-ID observability
* explicit response-body helpers
* idempotency support
* a supported transport adapter contract

These capabilities form the stable baseline of the project.

Future development should preserve and refine this foundation under the long-term maintenance policy.

## Compatibility policy

Within the 1.x series, documented public APIs should remain backward compatible whenever reasonably possible.

This includes:

* constructor behavior
* `request()` and convenience methods
* response API
* error API and error categories
* retry configuration and behavior
* pagination interfaces
* lifecycle hooks
* query parameter handling
* rate-limit API
* authentication helpers
* idempotency behavior
* transport adapter contract

Changes to undocumented implementation details do not require compatibility guarantees.

If a public interface must change incompatibly, the change should be deliberate, documented, and reserved for an appropriate major release.

Bug fixes may change behavior when the previous behavior was clearly incorrect, unsafe, or inconsistent with documented semantics. Such changes should include regression tests and release notes.

## Long-term maintenance policy (effective after v1.18)

Proactive feature expansion ends with v1.18. The core is functionally mature;
the default for subsequent changes is stabilization and maintenance, not growth.

* Prioritize security fixes, demonstrated defects, compatibility, documentation,
  and necessary tooling maintenance.
* Preserve documented 1.x contracts, Perl 5.8.8 compatibility, transport
  independence, and minimal mandatory runtime dependencies.
* Avoid speculative features, metric-only refactoring, feature-count competition,
  and unnecessary major releases. Refactor only for a concrete maintenance,
  correctness, or security benefit.
* New public capabilities are exceptional: require demonstrated cross-service
  need, no reasonable solution outside the core, satisfaction of every feature
  decision criterion below, regression tests, documentation, and explicit
  maintainer approval. The non-goals remain outside the core.
* Changes to this policy require explicit maintainer review and documented
  justification. Compatibility exceptions must follow the compatibility policy.
* Release when meaningful changes warrant it, not to meet a version-number or
  coverage target.

### Transition to steady-state maintenance

Track the transition in [issue #306](https://github.com/kawamurashingo/HTTP-API-Core/issues/306).
Confirm CPAN publication, reconcile outstanding roadmap work, resolve known
critical defects, verify public contracts and distribution tests, validate
representative real-world integrations, and verify that another maintainer can
understand, test, fix and prepare a release using documented procedures.
Observe operational stability for approximately three to six months. Review
progress in the first half of 2027 and target formal transition during 2027
only if the criteria are met. These are planning targets, not release deadlines.

Maintenance is not abandonment. Preserve reproducibility, knowledge transfer,
and the ability of downstream users to replace the library.

## Development direction

Post-1.0 development should prioritize refinement over feature count. After v1.18, the long-term maintenance policy above governs all proposals.

Good candidates include:

* improving diagnostics and error context
* improving interoperability with alternate transports
* strengthening tests around edge cases
* improving documentation and examples
* reducing unnecessary complexity
* making existing behavior more consistent and predictable

New features should not be added merely because they are convenient for one service.

Where possible, service-specific or protocol-specific behavior should live in modules built on top of `HTTP::API::Core`.

## Feature decision test

Before adding a feature to the core, ask:

1. Is this needed by many unrelated HTTP APIs?
2. Does centralizing it remove repetitive or error-prone client code?
3. Can its behavior be made predictable and testable?
4. Can it remain transport-independent?
5. Can we reasonably support this API for years?
6. Can it be added without unnecessarily breaking existing users?
7. Does it preserve the project's small, boring, dependency-light character?

After v1.18, all seven answers must be yes before a new feature can be considered. This is necessary but not sufficient: the exceptional-feature requirements in the long-term maintenance policy also apply.

## Changes to existing APIs

Because the project is now past 1.0, changing an existing public API should face a higher bar than adding an internal implementation improvement.

Before changing public behavior, consider:

* whether the problem can be solved without breaking compatibility
* whether a new optional capability can coexist with the existing API
* whether the existing behavior is documented
* whether downstream code is likely to depend on it
* whether the benefit justifies the compatibility cost
* whether the change belongs in a future major version instead

Backward compatibility is part of the value of the core.

## North star

The goal is not to have the most features.

The goal is for a Perl developer to be able to write:

```perl
use HTTP::API::Core;
```

and have a dependable foundation for API integration that remains understandable, maintainable, predictable, and compatible years later.
