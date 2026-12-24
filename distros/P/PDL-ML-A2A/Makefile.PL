use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME             => 'PDL::ML::A2A',
    DISTNAME         => 'PDL-ML-A2A',
    VERSION_FROM     => 'lib/PDL/ML/A2A.pm',
    ABSTRACT_FROM    => 'lib/PDL/ML/A2A.pm',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM        => {
        'HTTP::Tiny' => '0',
        'JSON::PP'   => '0',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-A2A.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-A2A',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-A2A/issues',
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
