use strict;
use warnings;

use ExtUtils::MakeMaker qw(WriteMakefile);

WriteMakefile(
    NAME             => 'Math::RiceMath::Cgt',
    VERSION_FROM     => 'lib/Math/RiceMath/Cgt.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Cgt.pm',
    MIN_PERL_VERSION => '5.020',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    PREREQ_PM        => {},
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-cgt/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-cgt.git',
                web  => 'https://github.com/ricemath/ricemath-cgt',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-cgt/issues' },
        },
    },
);
