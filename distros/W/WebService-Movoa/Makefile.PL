use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'WebService::Movoa',
    VERSION_FROM     => 'lib/WebService/Movoa.pm',
    ABSTRACT         => 'Zero-dependency Perl client and Streamable HTTP MCP helper for Movoa AI video generation',
    AUTHOR           => 'Movoa Studio <support@movoa.ai>',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'HTTP::Tiny' => 0,
        'JSON::PP'   => 0,
    },
    TEST_REQUIRES    => {
        'Test::More' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage => 'https://movoa.ai/',
        },
    },
);
