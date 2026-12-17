use strict;
use warnings;
use ExtUtils::MakeMaker;
WriteMakefile(
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    NAME             => 'Math::RiceMath::Roots',
    VERSION_FROM     => 'lib/Math/RiceMath/Roots.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Roots.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',

    META_MERGE => {
        'meta-spec' => { version => 2 },

        # MakeMaker adds this list to LICENSE above.
        license   => [qw(apache_2_0)],
        resources => {
            homepage   => 'https://github.com/ricemath/ricemath-roots/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-roots.git',
                web  => 'https://github.com/ricemath/ricemath-roots',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-roots/issues' },
        },
    },
);
