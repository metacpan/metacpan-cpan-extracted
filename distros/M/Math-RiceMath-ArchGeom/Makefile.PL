use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::ArchGeom',
    VERSION_FROM     => 'lib/Math/RiceMath/ArchGeom.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/ArchGeom.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-arch-geom/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-arch-geom.git',
                web  => 'https://github.com/ricemath/ricemath-arch-geom',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-arch-geom/issues' },
        },
    },
);
