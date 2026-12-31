use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use PDL::Core::Dev;

sub _has_ensmallen {
    my (@extra_inc) = @_;
    if ($ENV{CPLUS_INCLUDE_PATH}) {
        my $sep = $^O eq 'MSWin32' ? qr/[;:]/ : qr/:/;
        push @extra_inc, split $sep, $ENV{CPLUS_INCLUDE_PATH};
    }
    for my $inc (@extra_inc, '/usr/include', '/usr/local/include') {
        next unless defined $inc && length $inc;
        return 1 if -f $inc . '/ensmallen.hpp';
    }
    return 0;
}

sub _probe_mlpack {
    if (system('pkg-config', '--exists', 'mlpack', 'armadillo') == 0) {
        my $cf = `pkg-config --cflags mlpack armadillo`;
        my $lb = `pkg-config --libs mlpack armadillo`;
        chomp($cf, $lb);
        if ($? == 0 && length($lb)) {
            my @inc_dirs = ($cf =~ /-I(\S+)/g);
            for my $pkg (qw(ensmallen mlpack armadillo)) {
                my $incdir = `pkg-config --variable=includedir $pkg 2>&1`;
                chomp($incdir) if defined $incdir;
                push @inc_dirs, $incdir if $? == 0 && defined $incdir && -d $incdir;
            }
            die "mlpack found via pkg-config, but ensmallen.hpp was not found; install libensmallen-dev\n"
                unless _has_ensmallen(@inc_dirs);
            if ($^O eq 'MSWin32') {
                # Strip bogus MSYS2 mlpack.pc build-host path flags like -lD:/M/msys64/...
                $lb =~ s/-l[A-Za-z]:\S+//g;
            }
            return ($cf, $lb, 1);
        }
    }
    if (-f '/usr/include/mlpack.hpp' || -f '/usr/include/mlpack/core.hpp') {
        for my $inc ('/usr/include', '/usr/local/include') {
            if (-f $inc . '/mlpack.hpp' || -f $inc . '/mlpack/core.hpp') {
                die "mlpack headers found in $inc, but ensmallen.hpp was not found; install libensmallen-dev\n"
                    unless _has_ensmallen($inc);
                return ('-I' . $inc, '-larmadillo', 1);
            }
        }
    }
    if (eval { require Alien::MLPack; 1 }) {
        my $cf = Alien::MLPack->cflags // '';
        my $lb = Alien::MLPack->libs   // '-larmadillo';
        my @inc_dirs = ($cf =~ /-I(\S+)/g);
        die "Alien::MLPack found, but ensmallen.hpp was not found; install libensmallen-dev\n"
            unless _has_ensmallen(@inc_dirs);
        return ($cf, $lb, 0);
    }
    die "mlpack/armadillo C++ library not found via pkg-config, system headers, or Alien::MLPack. Install libmlpack-dev libarmadillo-dev libensmallen-dev (Debian/Ubuntu) or Alien::MLPack from CPAN.\n";
}

my ($cflags, $libs, $using_system) = _probe_mlpack();
my $pdl_inc      = PDL::Core::Dev::PDL_INCLUDE();
my $guess        = ExtUtils::CppGuess->new();
my %cpp_opts     = $guess->makemaker_options();
my $cpp_compiler = $guess->compiler_command() || 'g++';
my $cpp_libs     = $guess->linker_flags()     || '-lstdc++';
my $cpp_flags    = ($cpp_opts{CCFLAGS} || '') . ' -std=c++17';

my $blas_libs = $^O eq 'MSWin32' ? '-lopenblas' : '-lblas -llapack';

WriteMakefile(
    NAME               => 'PDL::ML::Engine::MLPack',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Engine/MLPack.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Engine/MLPack.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        'Alien::MLPack'       => '0.011',
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::CppGuess'  => '0.26',
        'PDL'                 => '2.093',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88', 'PDL::ML' => '0.006' },
    PREREQ_PM     => { 'PDL' => '2.093' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    LIBS          => [ $libs . ' ' . $blas_libs . ' ' . $cpp_libs ],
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
    my $pdldoc = PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    return $pdldoc . <<"END_MAKE";
CXX = $cpp_compiler
CXXFLAGS = $cpp_flags -O2 -fPIC

mlpack_bridge\$(OBJ_EXT): mlpack_bridge.cc mlpack_bridge.h
\t\$(CXX) \$(CXXFLAGS) -I. $cflags -c mlpack_bridge.cc -o mlpack_bridge\$(OBJ_EXT)
END_MAKE
}
