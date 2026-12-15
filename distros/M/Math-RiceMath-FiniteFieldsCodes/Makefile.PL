use strict;
use warnings;
use ExtUtils::MakeMaker qw(WriteMakefile);

WriteMakefile(
    NAME             => 'Math::RiceMath::FiniteFieldsCodes',
    VERSION_FROM     => 'lib/Math/RiceMath/FiniteFieldsCodes.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/FiniteFieldsCodes.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => {},
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    LICENSE          => 'mit',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage =>
                'https://github.com/ricemath/ricemath-finite-fields-codes/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-finite-fields-codes.git',
                web  => 'https://github.com/ricemath/ricemath-finite-fields-codes',
            },
            bugtracker =>
                { web => 'https://github.com/ricemath/ricemath-finite-fields-codes/issues', },
        },
    },
);
