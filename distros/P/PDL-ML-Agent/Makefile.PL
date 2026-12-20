use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'PDL::ML::Agent',
    DISTNAME         => 'PDL-ML-Agent',
    VERSION_FROM     => 'lib/PDL/ML/Agent.pm',
    ABSTRACT_FROM    => 'lib/PDL/ML/Agent.pm',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    PREREQ_PM        => {
        'JSON::PP' => '0',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/PDLPorters/PDL-ML-Agent.git',
                web  => 'https://github.com/PDLPorters/PDL-ML-Agent',
            },
            bugtracker => {
                web => 'https://github.com/PDLPorters/PDL-ML-Agent/issues',
            },
        },
    },
);
