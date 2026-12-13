use 5.014;
use strict;
use warnings;
use Config;
use ExtUtils::Configure 0.02;

WriteMakefile(
    NAME             => 'Rocket::Touchdown',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Rocket/Touchdown.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.014',
    TEST_REQUIRES    => {
        'Test::More'   => '0.98',
        'Math::BigInt' => '0',
        'File::Temp'   => '0',
    },
    PREREQ_PM => {
        'Game::Terminal::Kit' => '0.06',
        'Time::HiRes'         => '0',
    },
    EXE_FILES => ['bin/touchdown'],
    XS        => { 'Touchdown.xs' => 'Touchdown.c' },
    INC       => '-I. -Iinclude',
    probes    => [
        { name => 'integers', sub => sub { $Config{ivsize} >= 8 }, required => 1,
          no => 'Rocket::Touchdown needs a perl with 64 bit integers.' },
        { name => 'quiet', flag => '-Wno-compound-token-split-by-macro' },
    ],
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/ThisUsedToBeAnEmail/Rocket-Touchdown.git',
                web  => 'https://github.com/ThisUsedToBeAnEmail/Rocket-Touchdown',
            },
        },
    },
);
