use ExtUtils::MakeMaker;
use Config;

unless ($^O eq 'linux') {
    print "OS unsupported: Data::Pool::Shared requires Linux\n";
    exit 0;
}
if ($Config{ivsize} < 8) {
    print "OS unsupported: Data::Pool::Shared requires 64-bit integers (ivsize >= 8)\n";
    exit 0;
}

use Devel::PPPort;
Devel::PPPort::WriteFile();

my ($DEFINE, $INC) = ('-D_GNU_SOURCE', '-I.');
my $min_pdl = '2.100';
if (eval { require PDL; PDL->VERSION($min_pdl); require PDL::Core::Dev; 1 }) {
    $DEFINE .= ' -DHAVE_PDL';
    $INC    .= ' ' . PDL::Core::Dev::PDL_INCLUDE();
    print "PDL found: building the zero-copy slot_pdl path\n";
} else {
    print "PDL $min_pdl or later is required to build slot_pdl support\n";
}

WriteMakefile(
    NAME              => 'Data::Pool::Shared',
    VERSION_FROM      => 'lib/Data/Pool/Shared.pm',
    PREREQ_PM         => {},
    TEST_REQUIRES     => {
        'Test::More' => 0,
    },
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => 0,
        'Devel::PPPort' => 0,
    },
    ABSTRACT_FROM     => 'lib/Data/Pool/Shared.pm',
    META_MERGE        => {
        'meta-spec' => { version => 2 },
        dynamic_config => 1,
        prereqs => {
            runtime => { recommends => { 'PDL' => $min_pdl } },
        },
    },
    AUTHOR            => 'vividsnow',
    LICENSE           => 'perl_5',
    MIN_PERL_VERSION  => '5.022',
    LIBS              => [''],
    DEFINE            => $DEFINE,
    INC               => $INC,
    XS                => { 'Shared.xs' => 'Shared.c' },
    OBJECT            => 'Shared$(OBJ_EXT)',
    depend            => { 'Shared$(OBJ_EXT)' => 'pool.h' },
    clean             => { FILES => "*.bs *.o ppport.h Shared.c" },
);
