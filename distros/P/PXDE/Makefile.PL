use v5.36;
use ExtUtils::MakeMaker;
die "PXDE requires Linux\n" unless $^O eq 'linux';
require './lib/PXDE.pm';

WriteMakefile(
    NAME             => 'PXDE',
    VERSION_FROM     => 'lib/PXDE.pm',
    ABSTRACT_FROM    => 'lib/PXDE.pm',
    AUTHOR           => 'Joshua S. Day',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM        => PXDE->requirements,
    EXE_FILES        => ['bin/pxde'],
    TEST_REQUIRES    => {
        'Test::More' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/haxmeister/perl-PXDE.git',
                web  => 'https://github.com/haxmeister/perl-PXDE',
            },
            bugtracker => {
                web => 'https://github.com/haxmeister/perl-PXDE/issues',
            },
            homepage => 'https://github.com/haxmeister/perl-PXDE',
        },
    },
);
