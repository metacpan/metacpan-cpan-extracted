use v5.36;
use ExtUtils::MakeMaker;
die "PXDE::Panel requires Linux\n" unless $^O eq 'linux';
WriteMakefile(
    NAME => 'PXDE::Panel',
    VERSION_FROM => 'lib/PXDE/Panel.pm',
    ABSTRACT => 'X11 desktop panel for PXDE',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.036',
    EXE_FILES => ['bin/pxde-panel'],
    PREREQ_PM => {
        'Linux::Event' => '0.120',
        'RmlUi' => '0.05',
        'PXDE::XCB' => '0.001',
        'PXDE::X11' => '0.002',
    },
    TEST_REQUIRES => { 'Test::More' => 0 },
    META_MERGE => { 'meta-spec' => {version => 2},
        prereqs => {runtime => {suggests => {'PXDE::Service' => '0.001'}}}, resources => { repository => {
        type => 'git',
        url => 'https://github.com/haxmeister/PXDE-Panel.git',
        web => 'https://github.com/haxmeister/PXDE-Panel',
    }, bugtracker => { web => 'https://github.com/haxmeister/PXDE-Panel/issues' } } },
);
