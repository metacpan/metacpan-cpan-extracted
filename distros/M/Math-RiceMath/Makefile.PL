use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    VERSION_FROM     => 'lib/Math/RiceMath.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath.pm',
    MIN_PERL_VERSION => '5.020',
    LICENSE          => 'mit',
    PREREQ_PM        => {},
    TEST_REQUIRES    => { 'Test::More' => '0.98' },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage   => 'https://ricemath.com/',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath.git',
                web  => 'https://github.com/ricemath',
            },
            bugtracker => {
                web => 'https://github.com/ricemath/ricemath/issues',
            },
        },
    },
);
