# OpenCode Development Guidance

## Project Overview

**Qiime2::Artifact** (CPAN: `Qiime2-Artifact`) is a Perl module for parsing QIIME 2 artifact files (`.qza`/`.qzv`). The CLI tool `qzoom` extracts metadata, provenance, and file contents. Archives are read with core `IO::Uncompress::Unzip`.

## Core Commands

### Installation
```bash
dzil authordeps --missing | cpanm --notest
dzil listdeps --missing | cpanm --notest
```

### Testing
```bash
# All tests
dzil test --all

# Single test file
prove -Ilib t/12_basic_attributes.t

# Verbose output
prove -Ilib -v t/12_basic_attributes.t
```

### Distribution
```bash
dzil build
```

## Architecture

- **`lib/Qiime2/Artifact.pm`** — Core module. Reads ZIP archives, caches non-data entries (`VERSION`, metadata, provenance), extracts data files on demand. Parses with `YAML::PP`.
- **`bin/qzoom`** — CLI tool with options for info, extraction, BibTeX output, directory extraction.
- **`t/`** — Tests numbered by feature: 10=module load, 11=errors, 12=attributes, 13=provenance, 14=extract/debug, 15=viz, 16=bib.
- **`data/`** — Sample artifacts and malformed ZIPs for testing.
- **`dist.ini`** — Dist::Zilla config.

## Constraints

- Minimum Perl: 5.14
- `YAML::PP` version `< 0.38.1` (breaking change)
- Uses core `IO::Uncompress::Unzip`; no external `unzip` binary required
- QIIME 2 format: `{uuid}/{root}/{path}` — UUID is artifact ID, `root` is `data` or `provenance`
