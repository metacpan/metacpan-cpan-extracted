package CPAN::Discovery;
use 5.014;
use strict;
use warnings;
use JSON::PP ();

our $VERSION = '0.02';
my $snapshot = do { local $/; <DATA> };

sub search {
    my ($class, $term) = @_;
    $term = lc($term // '');
    my $rows = JSON::PP::decode_json($snapshot);
    return [ grep {
        my $row = $_;
        grep { index(lc($row->{$_}), $term) >= 0 } qw(module distribution purpose)
    } @$rows ];
}

sub lookup {
    my ($class, $name) = @_;
    return undef unless defined $name;
    my ($row) = grep { $_->{module} eq $name } @{$class->search($name)};
    return $row;
}

1;

=head1 NAME

CPAN::Discovery - Search an offline snapshot of Perl module requirements and reported tests

=head1 SYNOPSIS

    use CPAN::Discovery;
    my $matches = CPAN::Discovery->search('json');
    my $record  = CPAN::Discovery->lookup('HTTP::Tiny');
    print $record->{release_source}, "\n" if $record;

    # In a shell
    cpan-discovery --json HTTP::Tiny
    cpan-discovery --list

=head1 DESCRIPTION

This independent catalogue covers selected CPAN releases. It works offline
and does not load the modules it describes. Each distribution ships a fixed
snapshot. Check L<https://cpan-rescue.com/discovery/> for newer observations.
This is not an official CPAN index.

=head1 MISSION

Making Perl software discoverable by humans and AI.

CPAN::Discovery helps people and AI tools choose Perl modules using
evidence they can check, regardless of a module's popularity or visibility.
For each release, compare the declared Perl requirement with the environments
in which tests actually ran. Follow the dated sources and report any gaps.

=head1 SOFTWARE LONGEVITY

We want software written today to run on systems built twenty years ago
and to remain usable twenty years from now. Software deserves to be
discovered, understood and maintained for as long as it remains useful.

Keeping dated observations available offline helps future maintainers
understand which releases worked in which environments. The twenty-year
goal is an aspiration, not a compatibility guarantee.

=head1 METHODS

=head2 search($term)

Returns an array reference of fresh hashes. Matches a literal substring of
module, distribution or purpose, case insensitively. Omit the term to list all.

=head2 lookup($name)

Returns one record for an exact, case-sensitive module name or undef.

=head1 INTERPRETATION

C<version> is the distribution version. C<minimum_perl> is a declared
requirement or undef when unknown. See C<minimum_source>, C<release_source>
and the corresponding dates. C<checked_at> dates the release observation.
C<sampled_reports> and C<sampled_passes> count only retained examples for
that release. Zero does not establish failure. C<example_pass>, when present,
identifies one reported environment and its source. No result establishes
production suitability or security. The linked catalogue may change over time.

=head1 WEBSITE

L<https://cpan-rescue.com/discovery/>

Use the bilingual website to check for newer observations, inspect sources
and download evidence for selected releases as JSON.

=head1 AUTHOR

Shingo Kawamura (SHINGO)

=head1 LICENSE

Copyright 2026 Shingo Kawamura. This software is free software.
You may redistribute it and/or modify it under the same terms as Perl itself.
The accompanying factual snapshot identifies its external sources.

=cut

__DATA__
[
  {
    "module": "Data::Printer",
    "distribution": "Data-Printer",
    "version": "1.002001",
    "purpose": "debugging",
    "url": "https://cpan-rescue.com/discovery/modules/Data-Printer/",
    "release_source": "https://metacpan.org/release/GARU/Data-Printer-1.002001",
    "checked_at": "2026-12-06T04:47:27.679Z",
    "minimum_perl": "5.8.0",
    "minimum_source": "https://metacpan.org/release/GARU/Data-Printer-1.002001/view/README.md",
    "minimum_checked_at": "2026-12-05T22:45:36Z",
    "tests_checked_at": "2026-12-06T04:47:40.113Z",
    "tests_status": "observed",
    "sampled_reports": 60,
    "sampled_passes": 59,
    "example_pass": {
      "perl": "5.45.5",
      "os": "linux",
      "architecture": "x86_64-linux-thread-multi-ld",
      "reported_at": "2026-12-04T04:32:00Z",
      "source": "https://www.cpantesters.org/cpan/report/a5c7c314-ef9b-11f1-8893-a28a067ea948"
    }
  },
  {
    "module": "Text::CSV_PP",
    "distribution": "Text-CSV",
    "version": "2.06",
    "purpose": "csv",
    "url": "https://cpan-rescue.com/discovery/modules/Text-CSV_PP/",
    "release_source": "https://metacpan.org/release/ISHIGAKI/Text-CSV-2.06",
    "checked_at": "2026-12-06T04:47:44.271Z",
    "minimum_perl": "5.6.1",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/ISHIGAKI/Text-CSV-2.06",
    "minimum_checked_at": "2026-12-06T04:47:44.271Z",
    "tests_checked_at": "2026-12-06T04:47:55.087Z",
    "tests_status": "observed",
    "sampled_reports": 60,
    "sampled_passes": 59,
    "example_pass": {
      "perl": "5.40.0",
      "os": "darwin",
      "architecture": "darwin-thread-multi-ld-2level",
      "reported_at": "2026-12-05T11:18:00Z",
      "source": "https://www.cpantesters.org/cpan/report/9cb35952-f09d-11f1-8577-88dbbf74d6f2"
    }
  },
  {
    "module": "HTTP::Tiny",
    "distribution": "HTTP-Tiny",
    "version": "0.096",
    "purpose": "http",
    "url": "https://cpan-rescue.com/discovery/modules/HTTP-Tiny/",
    "release_source": "https://metacpan.org/release/HAARG/HTTP-Tiny-0.096",
    "checked_at": "2026-12-06T04:47:59.603Z",
    "minimum_perl": "5.6.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/HAARG/HTTP-Tiny-0.096",
    "minimum_checked_at": "2026-12-06T04:47:59.603Z",
    "tests_checked_at": "2026-12-06T04:48:21.542Z",
    "tests_status": "observed",
    "sampled_reports": 60,
    "sampled_passes": 48,
    "example_pass": {
      "perl": "5.24.4",
      "os": "openbsd",
      "architecture": "OpenBSD.amd64-openbsd-thread-multi",
      "reported_at": "2026-12-05T23:13:00Z",
      "source": "https://www.cpantesters.org/cpan/report/6f4aacea-f101-11f1-b994-9f6003e2095f"
    }
  },
  {
    "module": "JSON::PP",
    "distribution": "JSON-PP",
    "version": "4.19",
    "purpose": "json",
    "url": "https://cpan-rescue.com/discovery/modules/JSON-PP/",
    "release_source": "https://metacpan.org/release/ISHIGAKI/JSON-PP-4.19",
    "checked_at": "2026-12-24T22:22:03.278Z",
    "minimum_perl": null,
    "minimum_source": null,
    "minimum_checked_at": "2026-12-24T22:24:11.747Z",
    "tests_checked_at": "2026-12-24T22:22:20.378Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Path::Tiny",
    "distribution": "Path-Tiny",
    "version": "0.150",
    "purpose": "filesystem",
    "url": "https://cpan-rescue.com/discovery/modules/Path-Tiny/",
    "release_source": "https://metacpan.org/release/DAGOLDEN/Path-Tiny-0.150",
    "checked_at": "2026-12-24T22:22:03.320Z",
    "minimum_perl": "5.8.1",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/DAGOLDEN/Path-Tiny-0.150",
    "minimum_checked_at": "2026-12-24T22:22:03.320Z",
    "tests_checked_at": "2026-12-24T22:22:28.329Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "DBI",
    "distribution": "DBI",
    "version": "1.656",
    "purpose": "database",
    "url": "https://cpan-rescue.com/discovery/modules/DBI/",
    "release_source": "https://metacpan.org/release/HMBRAND/DBI-1.656",
    "checked_at": "2026-12-24T22:22:08.412Z",
    "minimum_perl": "5.12.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/HMBRAND/DBI-1.656",
    "minimum_checked_at": "2026-12-24T22:22:08.412Z",
    "tests_checked_at": "2026-12-24T22:22:33.627Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Try::Tiny",
    "distribution": "Try-Tiny",
    "version": "0.32",
    "purpose": "errors",
    "url": "https://cpan-rescue.com/discovery/modules/Try-Tiny/",
    "release_source": "https://metacpan.org/release/ETHER/Try-Tiny-0.32",
    "checked_at": "2026-12-24T22:22:14.808Z",
    "minimum_perl": "5.6.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/ETHER/Try-Tiny-0.32",
    "minimum_checked_at": "2026-12-24T22:22:14.808Z",
    "tests_checked_at": "2026-12-24T22:22:36.452Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "URI",
    "distribution": "URI",
    "version": "5.40",
    "purpose": "http",
    "url": "https://cpan-rescue.com/discovery/modules/URI/",
    "release_source": "https://metacpan.org/release/OALDERS/URI-5.40",
    "checked_at": "2026-12-24T22:22:22.420Z",
    "minimum_perl": "5.8.1",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/OALDERS/URI-5.40",
    "minimum_checked_at": "2026-12-24T22:22:22.420Z",
    "tests_checked_at": "2026-12-24T22:22:45.201Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "DateTime",
    "distribution": "DateTime",
    "version": "1.68",
    "purpose": "dates",
    "url": "https://cpan-rescue.com/discovery/modules/DateTime/",
    "release_source": "https://metacpan.org/release/DROLSKY/DateTime-1.68",
    "checked_at": "2026-12-24T22:22:30.128Z",
    "minimum_perl": "5.8.4",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/DROLSKY/DateTime-1.68",
    "minimum_checked_at": "2026-12-24T22:22:30.128Z",
    "tests_checked_at": "2026-12-24T22:22:51.815Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Text::Diff",
    "distribution": "Text-Diff",
    "version": "1.46",
    "purpose": "data",
    "url": "https://cpan-rescue.com/discovery/modules/Text-Diff/",
    "release_source": "https://metacpan.org/release/NEILB/Text-Diff-1.46",
    "checked_at": "2026-12-24T22:22:36.345Z",
    "minimum_perl": "5.6.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/NEILB/Text-Diff-1.46",
    "minimum_checked_at": "2026-12-24T22:22:36.345Z",
    "tests_checked_at": "2026-12-24T22:22:53.505Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Getopt::Long",
    "distribution": "Getopt-Long",
    "version": "2.58",
    "purpose": "cli",
    "url": "https://cpan-rescue.com/discovery/modules/Getopt-Long/",
    "release_source": "https://metacpan.org/release/JV/Getopt-Long-2.58",
    "checked_at": "2026-12-24T22:22:42.945Z",
    "minimum_perl": null,
    "minimum_source": null,
    "minimum_checked_at": "2026-12-24T22:24:11.747Z",
    "tests_checked_at": "2026-12-24T22:23:10.210Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "List::Util",
    "distribution": "Scalar-List-Utils",
    "version": "1.71",
    "purpose": "data",
    "url": "https://cpan-rescue.com/discovery/modules/List-Util/",
    "release_source": "https://metacpan.org/release/PEVANS/Scalar-List-Utils-1.71",
    "checked_at": "2026-12-24T22:22:51.956Z",
    "minimum_perl": "5.6.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/PEVANS/Scalar-List-Utils-1.71",
    "minimum_checked_at": "2026-12-24T22:22:51.956Z",
    "tests_checked_at": "2026-12-24T22:23:16.966Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "MIME::Base64",
    "distribution": "MIME-Base64",
    "version": "3.16",
    "purpose": "data",
    "url": "https://cpan-rescue.com/discovery/modules/MIME-Base64/",
    "release_source": "https://metacpan.org/release/CAPOEIRAB/MIME-Base64-3.16",
    "checked_at": "2026-12-24T22:22:56.955Z",
    "minimum_perl": "5.6.0",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/CAPOEIRAB/MIME-Base64-3.16",
    "minimum_checked_at": "2026-12-24T22:22:56.955Z",
    "tests_checked_at": "2026-12-24T22:23:22.572Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Archive::Tar",
    "distribution": "Archive-Tar",
    "version": "3.14",
    "purpose": "filesystem",
    "url": "https://cpan-rescue.com/discovery/modules/Archive-Tar/",
    "release_source": "https://metacpan.org/release/BINGOS/Archive-Tar-3.14",
    "checked_at": "2026-12-24T22:23:06.344Z",
    "minimum_perl": "5.5.30",
    "minimum_source": "https://fastapi.metacpan.org/v1/release/BINGOS/Archive-Tar-3.14",
    "minimum_checked_at": "2026-12-24T22:23:06.344Z",
    "tests_checked_at": "2026-12-24T22:23:35.224Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  },
  {
    "module": "Time::Piece",
    "distribution": "Time-Piece",
    "version": "1.41",
    "purpose": "dates",
    "url": "https://cpan-rescue.com/discovery/modules/Time-Piece/",
    "release_source": "https://metacpan.org/release/ESAYM/Time-Piece-1.41",
    "checked_at": "2026-12-24T22:23:20.745Z",
    "minimum_perl": null,
    "minimum_source": null,
    "minimum_checked_at": "2026-12-24T22:24:11.747Z",
    "tests_checked_at": "2026-12-24T22:23:37.370Z",
    "tests_status": "unavailable",
    "sampled_reports": 0,
    "sampled_passes": 0,
    "example_pass": null
  }
]
