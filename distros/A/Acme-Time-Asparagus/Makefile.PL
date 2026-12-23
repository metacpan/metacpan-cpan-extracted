use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Acme::Time::Asparagus',
    VERSION_FROM     => 'lib/Acme/Time/Asparagus.pm',
    AUTHOR           => 'Rich Bowen <rbowen@rcbowen.com>',
    ABSTRACT         => 'Time on the vegetable clock',
    MIN_PERL_VERSION => '5.006',
    PREREQ_PM        => {
        'Carp'       => 0,
        'Exporter'   => 0,
        'File::Spec' => 0,
        'JSON::PP'   => 0,
        'Test::More' => 0,
        'File::Temp' => 0,
        'File::Path' => 0,
    },
    LICENSE          => 'apache_2_0',
    EXE_FILES  => [qw(bin/veggietime)],
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/acme-time-asparagus.git',
                web  => 'https://github.com/rbowen/acme-time-asparagus',
            },
            bugtracker =>
                { web => 'https://github.com/rbowen/acme-time-asparagus/issues' },
        },
    },
);
