use ExtUtils::MakeMaker;
use Config;
unless ($^O eq 'linux') { print "OS unsupported: requires Linux\n"; exit 0 }
if ($Config{ivsize} < 8 || $Config{ptrsize} < 8) { print "OS unsupported: requires 64-bit\n"; exit 0 }
if ($Config{byteorder} !~ /^1234/) { print "OS unsupported: requires little-endian\n"; exit 0 }
use Devel::PPPort; Devel::PPPort::WriteFile();

my ($DEFINE, $INC) = ('-D_GNU_SOURCE', '-I.');
my $pdl_min = '2.100';
if (eval { require PDL; PDL->VERSION($pdl_min); require PDL::Core::Dev; 1 }) {
    $DEFINE .= ' -DHAVE_PDL';
    $INC    .= ' ' . PDL::Core::Dev::PDL_INCLUDE();   # for <pdlcore.h>
    print "PDL found: building the zero-copy as_pdl_alias C path\n";
} else {
    print "PDL $pdl_min or newer with PDL::Core::Dev is required for as_pdl_alias\n";
}

WriteMakefile(
    NAME               => 'Data::NDArray::Shared',
    VERSION_FROM       => 'lib/Data/NDArray/Shared.pm',
    PREREQ_PM          => {},
    TEST_REQUIRES      => { 'Test::More' => 0 },
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => 0, 'Devel::PPPort' => 0 },
    ABSTRACT_FROM      => 'lib/Data/NDArray/Shared.pm',
    AUTHOR             => 'vividsnow',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.022',
    LIBS               => [''],
    DEFINE             => $DEFINE,
    INC                => $INC,
    XS                 => { 'Shared.xs' => 'Shared.c' },
    OBJECT             => 'Shared$(OBJ_EXT)',
    depend             => { 'Shared$(OBJ_EXT)' => 'ndarray.h' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        dynamic_config => 1,
        prereqs => {
            runtime => { recommends => { 'PDL' => 0 } },   # optional: enables to_pdl/from_pdl/as_pdl_alias
        },
        resources => {
            repository => { type => 'git',
                url => 'https://github.com/vividsnow/perl5-data-ndarray-shared.git',
                web => 'https://github.com/vividsnow/perl5-data-ndarray-shared' },
            bugtracker => { web => 'https://github.com/vividsnow/perl5-data-ndarray-shared/issues' },
        },
    },
    clean              => { FILES => "*.bs *.o ppport.h Shared.c" },
);
