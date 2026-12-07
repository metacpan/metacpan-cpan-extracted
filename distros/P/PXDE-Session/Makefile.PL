use v5.36;
use ExtUtils::MakeMaker;
die "PXDE::Session requires Linux\n" unless $^O eq 'linux';
WriteMakefile(
    NAME => 'PXDE::Session',
    VERSION_FROM => 'lib/PXDE/Session.pm',
    ABSTRACT => 'Start and supervise a PXDE desktop session',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM => { 'Linux::Event' => '0.121', 'JSON::PP' => 0 },
    TEST_REQUIRES => { 'Test::More' => 0 },
    EXE_FILES => ['bin/pxde-session'],
    META_MERGE => {
        'meta-spec' => { version => 2 },
        no_index => { package => ['PXDE::Session::WMReady', 'PXDE::Session::ServiceReady', 'PXDE::Session::Autostart', 'PXDE::Session::Control'] },
        prereqs => { runtime => { recommends => { 'PXDE::XCB' => '0.001', 'PXDE::Service' => '0.001', 'PXDE::DesktopEntry' => '0.001' } } },
        resources => {
            repository => { type => 'git', url => 'https://github.com/haxmeister/perl-PXDE-Session.git', web => 'https://github.com/haxmeister/perl-PXDE-Session' },
            bugtracker => { web => 'https://github.com/haxmeister/perl-PXDE-Session/issues' },
        },
    },
);
