use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Spreadsheet::Security::CWE1236',
    AUTHOR           => 'Islam Ayoub <info@utilvo.com>',
    VERSION_FROM     => 'lib/Spreadsheet/Security/CWE1236.pm',
    ABSTRACT_FROM    => 'lib/Spreadsheet/Security/CWE1236.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',
    EXE_FILES        => ['bin/cwe1236-audit'],
    PREREQ_PM        => {
        'Carp'         => 0,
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
            'Spreadsheet::Security::CWE1236' => { file => 'lib/Spreadsheet/Security/CWE1236.pm', version => '1.00' },
        },
        resources     => {
            homepage   => 'https://utilvo.com/excel-tools',
            repository => {
                type => 'git',
                url  => 'https://git.sr.ht/~utilvo/cwe1236-spreadsheet-guard',
                web  => 'https://git.sr.ht/~utilvo/cwe1236-spreadsheet-guard',
            },
            bugtracker => { web => 'https://git.sr.ht/~utilvo/cwe1236-spreadsheet-guard' },
        },
    },
);
