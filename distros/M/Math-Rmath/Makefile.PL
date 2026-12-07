use v5.36;
use ExtUtils::MakeMaker;
use Config;
use File::Path qw(make_path);
use File::Basename qw(dirname);
use File::Find qw(find);
use File::Spec;

require './maint/configure.pl';
configure_rmath();
# snorm.c is included verbatim in the owning RNG translation unit so its
# file-local Box-Muller cache can be saved/restored per generator.
my @sources = grep { $_ ne 'snorm.c' } rmath_sources();
my @objects = map { my $s = $_; $s =~ s/\.c$/$Config{obj_ext}/; "build/$s" } @sources;
my $cc = $ENV{CC} // $Config{cc};
my $mathlib = '-lm';
# Some relocatable Perls have empty libpth. Ask GCC for its own search path
# instead of losing -lm during MakeMaker's library detection.
if ($^O ne 'MSWin32' && open my $probe, '-|', $cc, '-print-file-name=libm.so') {
    chomp(my $path = <$probe> // '');
    close $probe;
    $mathlib = '-L' . dirname($path) . ' -lm' if $path =~ m{\A/} && -f $path;
}
my %pm;
find(sub {
    return unless /\.pm\z/;
    my $target = File::Spec->abs2rel($File::Find::name, 'lib');
    $pm{$File::Find::name} = '$(INST_LIB)/' . $target;
}, 'lib');
$pm{'include/Native.h'} = '$(INST_LIB)/Math/Rmath/Native.h';

WriteMakefile(
    NAME => 'Math::Rmath',
    VERSION_FROM => 'lib/Math/Rmath.pm',
    ABSTRACT => 'Native vectorized bindings to standalone Rmath with R-compatible RNGs',
    AUTHOR => 'Dr Suman Khanal',
    LICENSE => 'gpl_2',
    MIN_PERL_VERSION => '5.036',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
    BUILD_REQUIRES => { 'ExtUtils::ParseXS' => 0 },
    CC => $cc,
    LD => $cc,
    PREREQ_PM => { 'Exporter' => 0, 'Scalar::Util' => 0 },
    TEST_REQUIRES => {
        'Test::More' => 0,
        'ExtUtils::CBuilder' => 0,
        'ExtUtils::ParseXS' => 0,
        'CPAN::Meta' => 0,
        'Pod::Simple' => 0,
        'Archive::Tar' => 0,
        'IO::Zlib' => 0,
        'JSON::PP' => 0,
        'File::Temp' => 0,
        'Digest::SHA' => 0,
        'IPC::Open3' => 0,
        'File::Copy' => 0,
        'Getopt::Long' => 0,
        'version' => 0,
    },
    INC => '-Ibuild -Iinclude -Ivendor/R/src/include -Ivendor/R/src/nmath',
    DEFINE => '-DMATHLIB_STANDALONE -DHAVE_CONFIG_H',
    CCFLAGS => join(' ', $Config{ccflags}, '-std=c11 -fno-fast-math',
        $ENV{CFLAGS} // '', $ENV{CPPFLAGS} // '', $ENV{NIX_CFLAGS_COMPILE} // ''),
    LIBS => [$mathlib],
    PM => \%pm,
    OBJECT => join(' ', 'Rmath$(OBJ_EXT)', @objects),
    clean => { FILES => 'build Rmath.c' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {},
        keywords => [qw(statistics probability random RNG vector Rmath)],
        no_index => { directory => [qw(t inc examples maint docs vendor)] },
    },
);

sub MY::postamble {
    my $rules = "\n";
    for my $src (@sources) {
        (my $obj = $src) =~ s/\.c$/\$(OBJ_EXT)/;
        $rules .= "build/$obj: vendor/R/src/nmath/$src build/config.h include/mathlib-bridge.h\n";
        $rules .= "\t\$(CCCMD) \$(CCCDLFLAGS) \$(DEFINE) -include include/mathlib-bridge.h -o build/$obj vendor/R/src/nmath/$src\n\n";
    }
    $rules .= "Rmath\$(OBJ_EXT): include/vector.h include/engine.h include/uniform.h include/reductions.h include/multinomial.h include/rng.h include/Native.h build/dispatch.h build/rng-kernels.h build/jump-matrices.h vendor/R/src/nmath/snorm.c\n";
    return $rules;
}
