use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Date::GoldenNumber',
    VERSION_FROM     => 'lib/Date/GoldenNumber.pm',
    AUTHOR           => 'Rich Bowen (rbowen@rcbowen.com)',
    ABSTRACT_FROM    => 'lib/Date/GoldenNumber.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.006',
    PREREQ_PM        => {
        'Carp'     => 0,
        'Exporter' => 0,
    },
    TEST_REQUIRES    => {
        'Test::More'  => 0,
        'Time::Local' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/date-goldennumber.git',
                web  => 'https://github.com/rbowen/date-goldennumber',
            },
            bugtracker => { web => 'https://github.com/rbowen/date-goldennumber/issues' },
        },
    },
);
