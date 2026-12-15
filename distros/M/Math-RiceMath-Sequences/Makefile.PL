use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::Sequences',
    VERSION_FROM     => 'lib/Math/RiceMath/Sequences.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Sequences.pm',
    MIN_PERL_VERSION => '5.020',
    LICENSE          => 'mit',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    PREREQ_PM        => {},
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-sequences/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-sequences.git',
                web  => 'https://github.com/ricemath/ricemath-sequences',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-sequences/issues' },
        },
    },
);
