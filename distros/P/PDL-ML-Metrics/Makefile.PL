use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME               => 'PDL::ML::Metrics',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Metrics.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Metrics.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => { 'PDL' => '2.093',  'ExtUtils::MakeMaker' => '0' },
    TEST_REQUIRES      => { 'Test::More' => '0.88' },
    PREREQ_PM          => { 'PDL' => '2.093', 'Carp' => '0' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-Metrics.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-Metrics',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-Metrics/issues',
            },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'PDL-ML-Metrics-*' },
);

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
