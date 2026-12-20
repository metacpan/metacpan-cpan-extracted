use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
    NAME             => 'PDL::ML::Transformers',
    DISTNAME         => 'PDL-ML-Transformers',
    VERSION_FROM     => 'lib/PDL/ML/Transformers.pm',
    ABSTRACT_FROM    => 'lib/PDL/ML/Transformers.pm',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM        => {
        'JSON::PP' => '0',
        'PDL'      => '2.093',
        'PDL::ML'  => '0.002',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-Transformers.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-Transformers',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-Transformers/issues',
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
