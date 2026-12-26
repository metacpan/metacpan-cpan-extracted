# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**Qiime2::Artifact** is a Perl module (CPAN: `Qiime2-Artifact`) for parsing and extracting metadata, provenance, and file contents from QIIME 2 artifact files (`.qza` and `.qzv`). It also ships a CLI tool `qzoom`. The module requires `unzip` to be installed on the system.

## Development Commands

This project uses [Dist::Zilla](https://dzil.org/) for distribution management.

```bash
# Install dependencies
dzil authordeps --missing | cpanm --notest
dzil listdeps --missing | cpanm --notest

# Run all tests
dzil test --all

# Run a single test file
prove -Ilib t/12_basic_attributes.t

# Run tests with verbose output
prove -Ilib -v t/12_basic_attributes.t

# Build the distribution
dzil build
```

## Architecture

- **`lib/Qiime2/Artifact.pm`** — The sole module. It uses `unzip -t` to list files inside a `.qza`/`.qzv` archive (which are ZIP files), then selectively extracts YAML metadata files (`VERSION`, `metadata.yaml`, provenance) via `unzip -p`. Parsing is done with `YAML::PP`. Key internal methods: `_read_artifact`, `_run`, `_get_provenance`.
- **`bin/qzoom`** — CLI script that wraps `Qiime2::Artifact` with options for info display, file extraction, BibTeX citation output, and directory extraction with optional renaming.
- **`t/`** — Test files numbered by feature area (10=unzip check, 11=load/validation errors, 12=attributes, 13=provenance, 14=options, 15=viz, 16=bib). Test data lives in `data/`.
- **`data/`** — Sample `.qza`/`.qzv` artifacts and intentionally malformed ZIPs used by tests.
- **`dist.ini`** — Dist::Zilla config. Version is sourced from `$Qiime2::Artifact::VERSION` in the module itself.

## Key Constraints

- Minimum Perl version: 5.14 (use only features available since then).
- YAML::PP version must be `< 0.38.1` (a known breaking change).
- The module depends on the external `unzip` binary being available; this is checked at object construction time.
- The `.qza`/`.qzv` format is `{uuid}/{root}/{path}` — the UUID is the artifact ID, `root` is `data` or `provenance`.
