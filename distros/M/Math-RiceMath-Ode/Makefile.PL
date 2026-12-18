use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::Ode',
    VERSION_FROM     => 'lib/Math/RiceMath/Ode.pm',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/Ode.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => { 'FFI::Platypus' => '2.00' },
    TEST_REQUIRES    => { 'Test2::V0'     => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://github.com/ricemath/ricemath-ode/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-ode.git',
                web  => 'https://github.com/ricemath/ricemath-ode'
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-ode/issues' },
        },
    },
);
