use 5.010;
use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use PDL::Core::Dev;

sub _probe_arrow {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    my $has_pc  = (system('pkg-config', '--exists', 'arrow', 'parquet') == 0);
    if ($has_pc) {
        my $cf = `pkg-config --cflags arrow parquet`;
        my $lb = `pkg-config --libs arrow parquet`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/arrow/api.h') {
        for my $inc ('/usr/include', '/usr/local/include') {
            return ('-I' . $inc, '-lparquet -larrow', 1) if -f $inc . '/arrow/api.h';
        }
        die 'PDL_USE_SYSTEM_LIBS set but system Apache Arrow/Parquet headers (arrow/api.h) not found; install libarrow-dev libparquet-dev' if $use_sys;
    }
    if (eval { require Alien::Arrow; 1 }) {
        return (Alien::Arrow->cflags // '', Alien::Arrow->libs // '-lparquet -larrow', 0);
    }
    warn "NA: Apache Arrow/Parquet C++ library not found via pkg-config, system headers, or Alien::Arrow. Install libarrow-dev libparquet-dev (Debian/Ubuntu) or Alien::Arrow from CPAN.\n";
    exit 0;
}

my ($cflags, $libs, $using_system) = _probe_arrow();
my $pdl_inc = PDL::Core::Dev::PDL_INCLUDE();

my $guess        = ExtUtils::CppGuess->new();
my %cpp_opts     = $guess->makemaker_options();
my $cpp_compiler = $guess->compiler_command() || 'g++';
my $cpp_libs     = $guess->linker_flags()     || '-lstdc++';
my $cpp_flags    = ($cpp_opts{CCFLAGS} || '') . ' -std=c++20';
my $extra_ldflags = $ENV{LDFLAGS} ? ' ' . $ENV{LDFLAGS} : '';

WriteMakefile(
    NAME               => 'PDL::IO::Arrow',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/IO/Arrow.pm',
    ABSTRACT_FROM      => 'lib/PDL/IO/Arrow.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::Arrow' => '0.011')),
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::CppGuess'  => '0.26',
        'PDL'                 => '2.080',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.080', 'Carp' => '0' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    LIBS          => [ $libs . ' -lparquet ' . $cpp_libs ],
    XS            => { 'Arrow.xs' => 'Arrow.c' },
    OBJECT        => 'Arrow$(OBJ_EXT) arrow_bridge$(OBJ_EXT)',
    LDDLFLAGS     => $Config{lddlflags} . $extra_ldflags,
    LDFLAGS       => $Config{ldflags}   . $extra_ldflags,
    macro         => { CXX => $cpp_compiler, CXXFLAGS => $cpp_flags },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-IO-Arrow.git', web => 'https://github.com/PDLPorters/PDL-IO-Arrow' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-IO-Arrow/issues' },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES => 'PDL-IO-Arrow-* Arrow.c Arrow.bs *.o' },
);

package MY;
sub postamble {
    return <<"MAKE_FRAG";
arrow_bridge\$(OBJ_EXT): arrow_bridge.cc arrow_bridge.h
\t\$(CXX) \$(CXXFLAGS) -O2 -fPIC $cflags -I. -c arrow_bridge.cc -o arrow_bridge\$(OBJ_EXT)
MAKE_FRAG
}
