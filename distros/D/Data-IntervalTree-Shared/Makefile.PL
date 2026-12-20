use ExtUtils::MakeMaker;
use Config;
unless ($^O eq 'linux') { print "OS unsupported: requires Linux\n"; exit 0 }
if ($Config{ivsize} < 8 || $Config{ptrsize} < 8) { print "OS unsupported: requires 64-bit\n"; exit 0 }
if ($Config{byteorder} !~ /^1234/) { print "OS unsupported: requires little-endian\n"; exit 0 }
require Devel::PPPort; Devel::PPPort::WriteFile();
WriteMakefile(
    NAME               => 'Data::IntervalTree::Shared',
    VERSION_FROM       => 'lib/Data/IntervalTree/Shared.pm',
    PREREQ_PM          => {},
    TEST_REQUIRES      => { 'Test::More' => 0 },
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => 0, 'Devel::PPPort' => 0 },
    ABSTRACT_FROM      => 'lib/Data/IntervalTree/Shared.pm',
    AUTHOR             => 'vividsnow',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.022',
    LIBS               => ['-lpthread'],
    DEFINE             => '-D_GNU_SOURCE',
    INC                => '-I.',
    XS                 => { 'Shared.xs' => 'Shared.c' },
    OBJECT             => 'Shared$(OBJ_EXT)',
    depend             => { 'Shared$(OBJ_EXT)' => 'intervaltree.h' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        dynamic_config => 1,
        resources => {
            repository => { type => 'git',
                url => 'https://github.com/vividsnow/perl5-data-intervaltree-shared.git',
                web => 'https://github.com/vividsnow/perl5-data-intervaltree-shared' },
            bugtracker => { web => 'https://github.com/vividsnow/perl5-data-intervaltree-shared/issues' },
        },
    },
    clean              => { FILES => "*.bs *.o ppport.h Shared.c" },
);
