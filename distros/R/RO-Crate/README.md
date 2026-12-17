# RO::Crate

Read, build, and write [RO-Crate](https://www.researchobject.org/ro-crate/)
(Research Object Crate) metadata in Perl — plus a `rocrate` command-line tool
for shell pipelines.

RO-Crate is a lightweight way to package research data together with
structured, machine-readable metadata in a single `ro-crate-metadata.json`
file (flattened JSON-LD). It is widely used for FAIR data and workflow
provenance. This distribution brings it to the large body of bioinformatics
pipelines and LIMS scripts written in Perl, so they can emit FAIR metadata
without being rewritten.

## Why another implementation

There are mature libraries for Python, Ruby and Java, but none for Perl. This
one is **pure Perl** (`Moo`, `Type::Tiny`, `Path::Tiny` — no XS, no compiler,
no `Alien`), so it installs on restricted systems where you have no admin
rights. Optional features (HTTPS lookups, YAML) degrade gracefully and never
block installation.

The internal model mirrors the flattened graph exactly, and **every entity
keeps its raw JSON-LD hash**. A read → modify → write cycle is byte-faithful:
the test suite round-trips the `ro-crate-py` and Galaxy reference crates
node-for-node with zero changes, so you can safely edit crates made by other
tools.

## Library

```perl
use RO::Crate;
use RO::Crate::Bio qw(annotate);

my $crate = RO::Crate->new(
    name        => 'E. coli variant calling',
    description => 'SNP calls from run 42',
    license     => 'https://creativecommons.org/licenses/by/4.0/',
);

my $author = $crate->add_person(
    'https://orcid.org/0000-0002-1825-0097',
    name => 'Josiah Carberry',
);

my $vcf = $crate->add_file('results/variants.vcf');
annotate($vcf, 'results/variants.vcf');     # EDAM + media type
$vcf->link(author => $author);

$crate->write('my_crate/', with_size => 1, checksum => 'sha256');

# Round-trip an existing crate, preserving every property
my $loaded = RO::Crate->load('my_crate/');
my @issues = $loaded->validate;
```

## Command-line tool

```sh
rocrate init my_crate --name "My dataset" --license CC-BY-4.0 \
        --author "https://orcid.org/0000-0002-1825-0097=Josiah Carberry"

rocrate add results/variants.vcf reads/*.fastq.gz -C my_crate --checksum sha256
rocrate person --orcid https://orcid.org/0000-0001-0002-0003 --name "A. N. Other" --author -C my_crate
rocrate describe my_crate
rocrate validate my_crate
rocrate zip -C my_crate -o my_crate.zip
```

Every command accepts `-h`. Anything the CLI does is also available from the
library.

## Modules

| Module                 | Role                                                            |
|------------------------|----------------------------------------------------------------|
| `RO::Crate`            | the crate: graph, builders, read/write, validation entry point |
| `RO::Crate::Entity`    | a node in the graph; raw-hash-backed, property-preserving       |
| `RO::Crate::Validator` | structural checks, reported as error/warning/notice issues      |
| `RO::Crate::Bio`       | format sniffing (FASTA/FASTQ/BAM/VCF/…), EDAM terms, checksums   |
| `RO::Crate::CLI`       | implementation of the `rocrate` tool                            |

## Install

```sh
perl Makefile.PL
make
make test
make install
```

or with a cpanfile-aware client:

```sh
cpanm --installdeps .
```

## Status & roadmap

Version 0.01. The core model, validation, bio helpers and CLI are complete and
tested. Planned next:

- Workflow Run Crate profiles (record command, tool versions, inputs/outputs)
  as pluggable profile modules.
- Optional HTTPS enrichment (ORCID names, licence labels) behind the `https`
  feature.
- BagIt packaging as an optional output.

## License

MIT License. Copyright (C) 2026 Quadram Institute Bioscience. See the
[LICENSE](LICENSE) file for details.

Author: Andrea Telatin.
