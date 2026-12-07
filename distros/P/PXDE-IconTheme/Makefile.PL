use v5.36;
use ExtUtils::MakeMaker;
WriteMakefile(
    NAME => 'PXDE::IconTheme',
    VERSION_FROM => 'lib/PXDE/IconTheme.pm',
    ABSTRACT => 'Find icon files in Linux desktop themes',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM => {},
    TEST_REQUIRES => { 'Test::More' => 0 },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => { type => 'git', url => 'https://github.com/haxmeister/perl-PXDE-IconTheme.git', web => 'https://github.com/haxmeister/perl-PXDE-IconTheme' },
            bugtracker => { web => 'https://github.com/haxmeister/perl-PXDE-IconTheme/issues' },
        },
        prereqs => { runtime => { suggests => { 'Linux::Event' => '0.120' } } },
    },
);
