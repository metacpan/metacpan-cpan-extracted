use 5.020;
use strict;
use warnings;

use ExtUtils::MakeMaker qw(WriteMakefile);

WriteMakefile(
    NAME             => 'Math::RiceMath::Teos10',
    VERSION_FROM     => 'lib/Math/RiceMath/Teos10.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Teos10.pm',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-teos10/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-teos10.git',
                web  => 'https://github.com/ricemath/ricemath-teos10',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-teos10/issues' },
        },
    },
);
