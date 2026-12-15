use 5.020;
use strict;
use warnings;

use ExtUtils::MakeMaker qw(WriteMakefile);

WriteMakefile(
    NAME             => 'Math::RiceMath::Dimensional',
    VERSION_FROM     => 'lib/Math/RiceMath/Dimensional.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Dimensional.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => {},
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    LICENSE          => 'mit',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',

    META_MERGE => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-dimensional/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-dimensional.git',
                web  => 'https://github.com/ricemath/ricemath-dimensional',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-dimensional/issues' },
        },
    },
);
