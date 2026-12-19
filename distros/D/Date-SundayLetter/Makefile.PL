use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Date::SundayLetter',
    VERSION_FROM     => 'lib/Date/SundayLetter.pm',
    AUTHOR           => 'Rich Bowen (rbowen@rcbowen.com)',
    ABSTRACT         => 'Calculates the Sunday Letters for a given year',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.006',
    PREREQ_PM        => {
        'Carp'     => 0,
        'Exporter' => 0,
    },
    TEST_REQUIRES    => {
        'Test::More' => 0,
        'POSIX'      => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/date-sundayletter.git',
                web  => 'https://github.com/rbowen/date-sundayletter',
            },
            bugtracker => { web => 'https://github.com/rbowen/date-sundayletter/issues' },
        },
    },
);
