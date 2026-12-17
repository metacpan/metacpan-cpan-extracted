use 5.020;
use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    NAME             => 'Math::RiceMath::Paraxial',
    VERSION_FROM     => 'lib/Math/RiceMath/Paraxial.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Paraxial.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },

        # MakeMaker merges LICENSE => 'mit' into this list.
        license   => [qw(apache_2_0)],
        resources => {
            homepage   => 'https://github.com/ricemath/ricemath-paraxial/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-paraxial.git',
                web  => 'https://github.com/ricemath/ricemath-paraxial',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-paraxial/issues' },
        },
    },
);
