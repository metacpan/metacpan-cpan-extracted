use v5.36;
use ExtUtils::MakeMaker;
die "PXDE::Service requires Linux\n" unless $^O eq 'linux';
WriteMakefile(
    NAME => 'PXDE::Service',
    VERSION_FROM => 'lib/PXDE/Service.pm',
    ABSTRACT_FROM => 'lib/PXDE/Service.pm',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.36.0',
    PREREQ_PM => { 'Linux::Event' => '0.120', 'PXDE::DesktopEntry' => '0.001', 'PXDE::IconTheme' => '0.002', 'JSON::PP' => 0 },
    TEST_REQUIRES => { 'Test::More' => 0 },
    EXE_FILES => ['bin/pxde-service'],
    META_MERGE => { 'meta-spec' => { version => 2 },
        prereqs => { runtime => { suggests => { 'PXDE::X11::Client' => '0.004' } } }, resources => {
        repository => { type => 'git', url => 'https://github.com/haxmeister/perl-PXDE-Service.git',
            web => 'https://github.com/haxmeister/perl-PXDE-Service' },
        bugtracker => { web => 'https://github.com/haxmeister/perl-PXDE-Service/issues' },
    } },
);
