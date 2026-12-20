use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
    NAME             => 'Math::Recaman',
    AUTHOR           => q{Simon Wistow <simon@thegestalt.org>},
    VERSION_FROM     => 'lib/Math/Recaman.pm',
    ABSTRACT_FROM    => 'lib/Math/Recaman.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88', # done_testing
        'File::Temp' => '0',
    },
    PREREQ_PM => {
    },
    EXE_FILES => [
        'bin/recaman',
    ],
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/simonwistow/Math-Recaman.git',
                web  => 'https://github.com/simonwistow/Math-Recaman',
            },
            bugtracker => {
                web => 'https://github.com/simonwistow/Math-Recaman/issues',
            },
        },
        prereqs     => {
            runtime   => {
                suggests => {
                    'Set::IntSpan' => '1.0',
                    'SVG' => '2.60',
                    'MIDI::Simple' => '0.80',
                    'Math::BigInt' => '1.0',
                },
            },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => 'Math-Recaman-*' },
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
