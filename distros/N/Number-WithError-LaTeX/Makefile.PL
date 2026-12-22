use 5.008;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Number::WithError::LaTeX',
    AUTHOR           => 'Steffen Mueller <github@steffen-mueller.net>',
    VERSION_FROM     => 'lib/Number/WithError/LaTeX.pm',
    ABSTRACT_FROM    => 'lib/Number/WithError/LaTeX.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.008',

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',
    },

    TEST_REQUIRES => {
        'Test::More' => '0.88',
    },

    PREREQ_PM => {
        'Number::WithError' => '1.10',
        'TeX::Encode'       => '0.4',
    },

    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/tsee/p5-Number-WithError-LaTeX.git',
                web  => 'https://github.com/tsee/p5-Number-WithError-LaTeX',
            },
            bugtracker => {
                web => 'https://github.com/tsee/p5-Number-WithError-LaTeX/issues',
            },
        },
    },

    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'Number-WithError-LaTeX-*' },
);
