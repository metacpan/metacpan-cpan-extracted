# PRAXO-CORE Perl

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Perl, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `Praxo::Core`
- registry: [CPAN (MetaCPAN index)](https://metacpan.org/dist/Praxo-Core)
- source_version: `0.12.3`
- published_version: `0.10.0`
- install_published: `cpanm Praxo::Core@0.10.0`
- install_source: `cpanm ./language/perl`
- source_tag: `perl/v0.12.3`
- tier: Core
- contract: `SPEC_VERSION` `0.3.0`
- documentation: https://axisvela.github.io/praxo-core/languages/perl/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/perl/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [community-governance](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/community-governance): Fixed synthetic issues produce four classified items and a review-only reviewer request. No GitHub API, closure or impersonation.
- [compliance-tracking](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/compliance-tracking): Fixed policy versions yield two changed sections and a duplicate removal; Core drafts review-only remediation. No filing, audit conclusion or live source.
- [localization-draft](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/localization-draft): Fixed market rules produce a review-only localized text draft. No translation engine, CMS or publication.
- [log-triage](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/log-triage): A small operations tutorial using the native Perl Core. The Agent has one fixed tool, `summarize_log`, which reads the tutorial's own log fixture and returns severity counts. The deterministic model then returns a structured report with an empty `mutating_actions` list. It does not read arbitrary files, execute shell commands, send alerts, or change the log.
- [news-factcheck](https://github.com/axisvela/praxo-core/tree/main/language/perl/Tutorial/news-factcheck): A bounded first slice of MD-02, not a truth-verification service. It compares fixed source excerpts for one synthetic article, cites a contradiction and drafts a review-only fact-check. No live news crawl, publish or truth guarantee.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/perl/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing Perl host without owning its identity, data, or business effects.
- [compliance-tracking-review](https://github.com/axisvela/praxo-core/tree/main/language/perl/application/compliance-tracking-review): A native Perl reference application that reads fixed compliance records and drafts a review-only action. It can be mounted in Mojolicious, Dancer2, or a Plack/PSGI host while the host owns records and evidence retention.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`Praxo::Adapters::OpenAICompatible`; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason)
- Anthropic model: native (`Praxo::Adapters::Anthropic`; `generate_stream` reassembles Anthropic SSE)
- Gemini model: native (`Praxo::Adapters::Gemini`; `generate_stream` reassembles Gemini SSE)
- MCP client: native (`Praxo::Adapters::MCP`; stdio, plus `Praxo::Adapters::MCPHTTP` for Streamable HTTP 2025-03-26)
- Harmovela sink: native (`Praxo::Adapters::Harmovela`)
- OpenTelemetry sink: native (transport seam) (`Praxo::Adapters::Otel`; caller supplies transport)
- Subagent delegation: native (synchronous seam) (`subagent_run`; no asynchronous manager)
- Retriever: native (`document`, `func_retriever`, `retrieve_documents`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the published version and read the
  canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-perl>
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
