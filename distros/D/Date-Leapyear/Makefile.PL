use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Date::Leapyear',
    VERSION_FROM     => 'lib/Date/Leapyear.pm',
    ABSTRACT         => 'Is a particular year a leap year?',
    AUTHOR           => 'Rich Bowen (rbowen@rcbowen.com)',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.006',
    PREREQ_PM        => {
        'Carp'     => 0,
        'Exporter' => '5.57',
    },
    TEST_REQUIRES    => {
        'Test::More' => '0.88',
        'File::Spec' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage   => 'https://dates.rcbowen.com/modules/date-leapyear/',
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/date-leapyear.git',
                web  => 'https://github.com/rbowen/date-leapyear',
            },
            bugtracker => { web => 'https://github.com/rbowen/date-leapyear/issues' },
        },
    },
);
