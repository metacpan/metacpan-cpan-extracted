use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    NAME             => 'Math::RiceMath::AstroObs',
    VERSION_FROM     => 'lib/Math/RiceMath/AstroObs.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/AstroObs.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-astro-obs/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-astro-obs.git',
                web  => 'https://github.com/ricemath/ricemath-astro-obs',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-astro-obs/issues' },
        },
    },
);
