use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use PDL::Core::Dev;

sub _probe_faiss {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    if (system('pkg-config', '--exists', 'faiss') == 0) {
        my $cf = `pkg-config --cflags faiss`;
        my $lb = `pkg-config --libs faiss`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/faiss/Index.h') {
        for my $inc ('/usr/include', '/usr/local/include') {
            return ('-I' . $inc, '-lfaiss', 1) if -f $inc . '/faiss/Index.h';
        }
        die 'PDL_USE_SYSTEM_LIBS set but system FAISS header (faiss/Index.h) not found; install libfaiss-dev' if $use_sys;
    }
    if (eval { require Alien::FAISS; 1 }) {
        return (Alien::FAISS->cflags // '', Alien::FAISS->libs // '-lfaiss', 0);
    }
    warn "NA: FAISS C++ library not found via pkg-config, system headers, or Alien::FAISS. Install libfaiss-dev (Debian/Ubuntu) or Alien::FAISS from CPAN.\n";
    exit 0;
}

my ($cflags, $libs, $using_system) = _probe_faiss();
my $pdl_inc      = PDL::Core::Dev::PDL_INCLUDE();
my $guess        = ExtUtils::CppGuess->new();
my %cpp_opts     = $guess->makemaker_options();
my $cpp_compiler = $guess->compiler_command() || 'g++';
my $cpp_libs     = $guess->linker_flags()     || '-lstdc++';
my $cpp_flags    = ($cpp_opts{CCFLAGS} || '') . ' -std=c++17';

WriteMakefile(
    NAME               => 'PDL::ML::Vector::FAISS',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Vector/FAISS.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Vector/FAISS.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::FAISS' => '0.011')),
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::CppGuess'  => '0.26',
        'PDL'                 => '2.093',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.093' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    LIBS          => [ $libs . ' -lgomp -lblas -llapack ' . $cpp_libs ],
    ($^O eq 'darwin' ? (dynamic_lib => { OTHERLDFLAGS => "$libs -framework Accelerate" }) : ()),
    OBJECT        => 'FAISS$(OBJ_EXT) faiss_bridge$(OBJ_EXT)',
    XS            => { 'FAISS.xs' => 'FAISS.c' },
    clean         => { FILES => 'PDL-ML-Vector-FAISS-* *.o FAISS.bs FAISS.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Vector-FAISS.git', web => 'https://github.com/PDLPorters/PDL-ML-Vector-FAISS' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Vector-FAISS/issues' },
        },
    },
);

package MY;
sub postamble {
    return <<"END_MAKE";
CXX = $cpp_compiler
CXXFLAGS = $cpp_flags -O2 -fPIC

faiss_bridge\$(OBJ_EXT): faiss_bridge.cc faiss_bridge.h
\t\$(CXX) \$(CXXFLAGS) -I. $cflags -c faiss_bridge.cc -o faiss_bridge\$(OBJ_EXT)
END_MAKE
}
