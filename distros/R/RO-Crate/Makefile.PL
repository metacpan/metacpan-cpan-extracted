use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'RO::Crate',
    AUTHOR           => 'Andrea Telatin <andrea.telatin@quadram.ac.uk>',
    VERSION_FROM     => 'lib/RO/Crate.pm',
    ABSTRACT         => 'Read, build, and write RO-Crate (Research Object Crate) metadata',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',
    EXE_FILES        => ['bin/rocrate'],

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
    },
    PREREQ_PM => {
        # pure-Perl runtime dependencies
        'Moo'        => '2.000000',
        'Type::Tiny' => '1.000000',
        'Path::Tiny' => '0.100',
        # core, but pinned so cpan clients are explicit
        'JSON::PP'     => '0',
        'Digest::SHA'  => '0',
        'Getopt::Long' => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.96',
    },

    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/telatin/perl-ro-crate.git',
                web  => 'https://github.com/telatin/perl-ro-crate',
            },
            bugtracker => { web => 'https://github.com/telatin/perl-ro-crate/issues' },
        },
        prereqs => {
            runtime => {
                # Optional: enables HTTPS metadata lookups (e.g. ORCID). The
                # module degrades gracefully when these are absent, so they
                # must never block installation on restricted systems.
                recommends => {
                    'IO::Socket::SSL' => '0',
                    'Net::SSLeay'     => '0',
                },
                suggests => {
                    'YAML::PP' => '0',   # sample-sheet / config helpers
                },
            },
        },
        keywords => [qw(RO-Crate FAIR metadata bioinformatics JSON-LD provenance)],
    },

    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'RO-Crate-* *.zip' },
);
