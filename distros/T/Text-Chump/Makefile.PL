use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
    NAME             => 'Text::Chump',
    AUTHOR           => q{Simon Wistow <simon@thegestalt.org>},
    VERSION_FROM     => 'lib/Text/Chump.pm',
    ABSTRACT_FROM    => 'lib/Text/Chump.pm',
    LICENSE          => 'perl',
    MIN_PERL_VERSION => '5.006',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',  # writes MYMETA and knows TEST_REQUIRES
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88',  # note, done_testing
    },
    PREREQ_PM => {
        'Scalar::Util'     => '1.01',  # weaken
        'Tie::IxHash'      => '0',
        'URI::Find'        => '20140709', # stopped adding a trailing slash to bare host URLs
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/simonwistow/text-chump.git',
                web  => 'https://github.com/simonwistow/text-chump',
            },
            bugtracker => {
                web => 'https://github.com/simonwistow/text-chump/issues',
            },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => 'Text-Chump-*' },
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless (eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 }) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}

unless (eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 }) {
    my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$build_requires} = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
    unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
    unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
    unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);
