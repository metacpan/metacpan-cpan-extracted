use ExtUtils::MakeMaker;
use Config;

unless ($^O eq 'linux') {
    print "OS unsupported: Data::Sync::Shared requires Linux\n";
    exit 0;
}
if ($Config{ivsize} < 8 || $Config{ptrsize} < 8) {
    print "OS unsupported: Data::Sync::Shared requires a 64-bit perl (ivsize and ptrsize >= 8)\n";
    exit 0;
}

use Devel::PPPort;
Devel::PPPort::WriteFile();

WriteMakefile(
    NAME              => 'Data::Sync::Shared',
    VERSION_FROM      => 'lib/Data/Sync/Shared.pm',
    PREREQ_PM         => {},
    TEST_REQUIRES     => {
        'Test::More' => 0,
    },
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => 0,
        'Devel::PPPort' => 0,
    },
    ABSTRACT_FROM     => 'lib/Data/Sync/Shared.pm',
    AUTHOR            => 'vividsnow',
    LICENSE           => 'perl_5',
    MIN_PERL_VERSION  => '5.022',
    LIBS              => ['-lpthread'],
    DEFINE            => '-D_GNU_SOURCE',
    INC               => '-I.',
    XS                => { 'Shared.xs' => 'Shared.c' },
    OBJECT            => 'Shared$(OBJ_EXT)',
    META_MERGE        => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => { type => 'git',
                url => 'https://github.com/vividsnow/perl5-data-sync-shared.git',
                web => 'https://github.com/vividsnow/perl5-data-sync-shared' },
            bugtracker => { web => 'https://github.com/vividsnow/perl5-data-sync-shared/issues' },
        },
    },
    clean             => { FILES => "*.bs *.o ppport.h Shared.c" },
);
