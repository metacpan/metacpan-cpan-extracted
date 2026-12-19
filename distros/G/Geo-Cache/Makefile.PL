use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Geo::Cache',
    VERSION_FROM     => 'lib/Geo/Cache.pm',
    AUTHOR           => 'Rich Bowen (rbowen@rcbowen.com)',
    ABSTRACT         => 'Read geocaching.com Pocket Query files',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'Carp'        => 0,
        'XML::LibXML' => 0,
        'DateTime::Format::ISO8601' => 0,
    },
    TEST_REQUIRES    => {
        'Test::More' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/rbowen/geo-cache.git',
                web  => 'https://github.com/rbowen/geo-cache',
            },
            bugtracker => { web => 'https://github.com/rbowen/geo-cache/issues' },
        },
    },
);
