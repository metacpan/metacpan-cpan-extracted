use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME             => 'PDL::ML::Vision',
    DISTNAME         => 'PDL-ML-Vision',
    VERSION_FROM     => 'lib/PDL/ML/Vision.pm',
    ABSTRACT_FROM    => 'lib/PDL/ML/Vision.pm',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM        => {
        'PDL'     => '2.093',
        'PDL::ML' => '0.002',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-Vision.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-Vision',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-Vision/issues',
            },
        },
    },
);

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
