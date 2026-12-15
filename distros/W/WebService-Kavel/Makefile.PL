use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'WebService::Kavel',
    AUTHOR           => 'Kavel Studio <support@kavel.ai>',
    VERSION_FROM     => 'lib/WebService/Kavel.pm',
    ABSTRACT         => 'Perl Streamable HTTP MCP, LRC cue, and 4K AI video/image client for Kavel',
    LICENSE          => 'mit',
    EXE_FILES        => ['bin/kavel'],
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'HTTP::Tiny'      => '0.056',
        'JSON::PP'        => 0,
        'Time::HiRes'     => 0,
        'IO::Socket::SSL' => '1.56',
        'Net::SSLeay'     => '1.49',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage   => 'https://www.kavel.ai/video/veo-3-1',
            repository => {
                type => 'git',
                url  => 'https://github.com/CodeByJJ/kavel-perl.git',
                web  => 'https://github.com/CodeByJJ/kavel-perl',
            },
            bugtracker => {
                web => 'https://github.com/CodeByJJ/kavel-perl/issues',
            },
        },
    },
);
