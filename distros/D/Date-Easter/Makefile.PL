use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    'NAME'             => 'Date::Easter',
    'VERSION_FROM'     => 'lib/Date/Easter.pm',    # finds $VERSION
    'ABSTRACT_FROM'    => 'lib/Date/Easter.pm',
    'AUTHOR'           => 'Rich Bowen <rbowen@rcbowen.com>',
    'LICENSE'          => 'apache_2_0',
    'MIN_PERL_VERSION' => '5.008003',
    'PREREQ_PM'        => {
        'Exporter'    => 0,
        'Carp'        => 0,
    },
    'TEST_REQUIRES' => {
        'Test::More' => 0,
    },
    'EXE_FILES'  => ['bin/easter'],
    'META_MERGE' => {
        'meta-spec' => { version => 2 },
        prereqs     => {
            runtime => { recommends => { 'DateTime' => 0 } },
        },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/date-easter.git',
                web  => 'https://github.com/rbowen/date-easter',
            },
            bugtracker => {
                web => 'https://github.com/rbowen/date-easter/issues',
            },
        },
    },
);
