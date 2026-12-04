use v5.38;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
    NAME               => 'Logic::Relational::MCP',
    AUTHOR             => ['Matt Johnson <mjohnson@affectivesilicon.com>'],
    VERSION_FROM       => 'lib/Logic/Relational/MCP.pm',
    ABSTRACT_FROM      => 'lib/Logic/Relational/MCP.pm',
    LICENSE            => 'gpl_3',
    MIN_PERL_VERSION   => '5.038000',
    EXE_FILES          => ['bin/logic-relational-mcp'],
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
    },
    PREREQ_PM => {
        'Logic::Relational' => '0.10',
        'MCP'               => '0.15',
        'JSON::PP'          => '0',
        'Getopt::Long'      => '0',
    },
    TEST_REQUIRES => {
        'Test2::V0'   => '0.000155',
        'Mojolicious' => '0',
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES    => 'Logic-Relational-MCP-*' },
);

unless ( eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 } ) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
    @{ $WriteMakefileArgs{PREREQ_PM} }{ keys %$test_requires } = values %$test_requires;
}

unless ( eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 } ) {
    my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
    @{ $WriteMakefileArgs{PREREQ_PM} }{ keys %$build_requires } = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
    unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
    unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
    unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);
