use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'PDL::ML::A2A',
    DISTNAME         => 'PDL-ML-A2A',
    VERSION_FROM     => 'lib/PDL/ML/A2A.pm',
    ABSTRACT_FROM    => 'lib/PDL/ML/A2A.pm',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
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
