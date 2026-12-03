use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'PDF::ISO32000::Audit',
    AUTHOR           => 'Islam Ayoub <info@utilvo.com>',
    VERSION_FROM     => 'lib/PDF/ISO32000/Audit.pm',
    ABSTRACT_FROM    => 'lib/PDF/ISO32000/Audit.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.014',
    EXE_FILES        => ['bin/pdf-iso32000-audit'],
    PREREQ_PM        => {
        'Carp'         => 0,
        'Digest::SHA'  => 0,
        'Getopt::Long' => 0,
        'JSON::PP'     => 0,
    },
    TEST_REQUIRES    => {
        'Test::More'   => '0.98',
        'File::Temp'   => 0,
    },
    META_MERGE       => {
        'meta-spec'   => { version => 2 },
        'x_authority' => 'cpan:UTILVO',
        provides      => {
            'PDF::ISO32000::Audit' => {
                file    => 'lib/PDF/ISO32000/Audit.pm',
                version => '1.00',
            },
            'PDF::ISO32000::Audit::PDFUA' => {
                file    => 'lib/PDF/ISO32000/Audit/PDFUA.pm',
                version => '1.00',
            },
            'PDF::ISO32000::Audit::Incremental' => {
                file    => 'lib/PDF/ISO32000/Audit/Incremental.pm',
                version => '1.00',
            },
            'PDF::ISO32000::Audit::CycloneDX' => {
                file    => 'lib/PDF/ISO32000/Audit/CycloneDX.pm',
                version => '1.00',
            },
        },
        resources     => {
            homepage   => 'https://utilvo.com/pdf-tools',
            repository => {
                type => 'git',
                url  => 'https://git.sr.ht/~utilvo/pdf-iso32000-audit',
                web  => 'https://git.sr.ht/~utilvo/pdf-iso32000-audit',
            },
            bugtracker => {
                web => 'https://git.sr.ht/~utilvo/pdf-iso32000-audit',
            },
        },
        keywords => [
            'pdf', 'iso32000', 'pdfua', 'accessibility', 'matterhorn',
            'cyclonedx', 'sbom', 'cbom', 'forensics', 'sanitization',
        ],
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'PDF-ISO32000-Audit-*' },
);
