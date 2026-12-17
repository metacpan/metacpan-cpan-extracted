use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::Conjunction',
    VERSION_FROM     => 'lib/Math/RiceMath/Conjunction.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Conjunction.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-conjunction/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-conjunction.git',
                web  => 'https://github.com/ricemath/ricemath-conjunction',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-conjunction/issues' },
        },
    },
);
