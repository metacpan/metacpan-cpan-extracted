use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use PDL::Core::Dev;

sub _probe_mlpack {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    if (system('pkg-config', '--exists', 'mlpack', 'armadillo') == 0) {
        my $cf = `pkg-config --cflags mlpack armadillo`;
        my $lb = `pkg-config --libs mlpack armadillo`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/mlpack.hpp' || -f '/usr/include/mlpack/core.hpp') {
        for my $inc ('/usr/include', '/usr/local/include') {
            if (-f $inc . '/mlpack.hpp' || -f $inc . '/mlpack/core.hpp') {
                return ('-I' . $inc, '-larmadillo', 1);
            }
        }
        die 'PDL_USE_SYSTEM_LIBS set but system mlpack headers (mlpack.hpp) not found; install libmlpack-dev libarmadillo-dev' if $use_sys;
    }
    if (eval { require Alien::MLPack; 1 }) {
        return (Alien::MLPack->cflags // '', Alien::MLPack->libs // '-larmadillo', 0);
    }
    warn "NA: mlpack/armadillo C++ library not found via pkg-config, system headers, or Alien::MLPack. Install libmlpack-dev libarmadillo-dev (Debian/Ubuntu) or Alien::MLPack from CPAN.\n";
    exit 0;
}

my ($cflags, $libs, $using_system) = _probe_mlpack();
my $pdl_inc      = PDL::Core::Dev::PDL_INCLUDE();
my $guess        = ExtUtils::CppGuess->new();
my %cpp_opts     = $guess->makemaker_options();
my $cpp_compiler = $guess->compiler_command() || 'g++';
my $cpp_libs     = $guess->linker_flags()     || '-lstdc++';
my $cpp_flags    = ($cpp_opts{CCFLAGS} || '') . ' -std=c++17';

WriteMakefile(
    NAME               => 'PDL::ML::Engine::MLPack',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Engine/MLPack.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Engine/MLPack.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::MLPack' => '0.011')),
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::CppGuess'  => '0.26',
        'PDL'                 => '2.093',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88', 'PDL::ML' => '0.002' },
    PREREQ_PM     => { 'PDL' => '2.093' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    LIBS          => [ $libs . ' -lblas -llapack ' . $cpp_libs ],
    ($^O eq 'darwin' ? (dynamic_lib => { OTHERLDFLAGS => "$libs -framework Accelerate" }) : ()),
    OBJECT        => 'MLPack$(OBJ_EXT) mlpack_bridge$(OBJ_EXT)',
    XS            => { 'MLPack.xs' => 'MLPack.c' },
    clean         => { FILES => 'PDL-ML-Engine-MLPack-* *.o MLPack.bs MLPack.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Engine-MLPack.git', web => 'https://github.com/PDLPorters/PDL-ML-Engine-MLPack' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Engine-MLPack/issues' },
        },
    },
);

package MY;
sub postamble {
    return <<"END_MAKE";
CXX = $cpp_compiler
CXXFLAGS = $cpp_flags -O2 -fPIC

mlpack_bridge\$(OBJ_EXT): mlpack_bridge.cc mlpack_bridge.h
\t\$(CXX) \$(CXXFLAGS) -I. $cflags -c mlpack_bridge.cc -o mlpack_bridge\$(OBJ_EXT)
END_MAKE
}
