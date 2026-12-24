use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME               => 'PDL::ML::NDArray',
    DISTNAME           => 'PDL-ML-NDArray',
    VERSION_FROM       => 'lib/PDL/ML/NDArray.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/NDArray.pm',
    AUTHOR             => 'C.J. Collier <cjac@google.com>',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM          => {
        'PDL'      => '2.093',
        'XSLoader' => '0',
    },
    INC                => '-Iinclude ' . PDL::Core::Dev::PDL_INCLUDE(),
    LIBS               => [ ($^O eq 'MSWin32' ? '-lpthread' : '-lpthread') ],
    XS                 => { 'NDArray.xs' => 'NDArray.c' },
    OBJECT             => 'NDArray$(OBJ_EXT)',
    clean              => { FILES => 'PDL-ML-NDArray-* *.o NDArray.bs NDArray.c' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-NDArray.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-NDArray',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-NDArray/issues',
            },
        },
    },
);
