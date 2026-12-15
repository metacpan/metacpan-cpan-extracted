use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Math::RiceMath::GraphInvariants',
    VERSION_FROM     => 'lib/Math/RiceMath/GraphInvariants.pm',
    ABSTRACT_FROM    => 'lib/Math/RiceMath/GraphInvariants.pm',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => {},
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    TEST_REQUIRES    => { 'Test2::V0' => 0 },
    LICENSE          => 'mit',
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            homepage =>
                'https://github.com/ricemath/ricemath-graph-invariants/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-graph-invariants.git',
                web  => 'https://github.com/ricemath/ricemath-graph-invariants',
            },
            bugtracker =>
                { web => 'https://github.com/ricemath/ricemath-graph-invariants/issues', },
        },
    },
);
