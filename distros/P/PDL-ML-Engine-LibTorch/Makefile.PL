use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use File::Spec;
use Alien::LibTorch;
use PDL::Core::Dev;

sub _resolve_torch_libs {
  my ($raw_libs) = @_;
  my $libs = defined($raw_libs) && length($raw_libs) ? $raw_libs : '-ltorch -ltorch_cpu -lc10';
  my @lib_dirs = ($libs =~ /-L(\S+)/g);
  my @probe_dirs = (
    @lib_dirs,
    ($ENV{LIBTORCH_DIR} ? File::Spec->catdir($ENV{LIBTORCH_DIR}, 'lib') : ()),
    '/usr/local/lib',
    '/usr/lib/aarch64-linux-gnu',
    '/usr/lib/x86_64-linux-gnu',
    '/usr/lib64',
    '/usr/lib',
  );
  my ($found_dir, $has_c10);
  for my $d (@probe_dirs) {
    next unless defined($d) && -d $d;
    my $c10 = glob(File::Spec->catfile($d, 'libc10.*'))
           || glob(File::Spec->catfile($d, 'c10.lib'));
    my $cpu = glob(File::Spec->catfile($d, 'libtorch_cpu.*'))
           || glob(File::Spec->catfile($d, 'torch_cpu.lib'));
    if ($c10 || $cpu) {
      $found_dir = $d;
      $has_c10   = $c10 ? 1 : 0;
      last;
    }
  }
  if ($found_dir && !grep { $_ eq $found_dir } @lib_dirs) {
    my $rpath = $^O eq 'MSWin32' ? '' : "-Wl,-rpath,$found_dir ";
    $libs = "-L$found_dir ${rpath}$libs";
  }
  if (defined($has_c10) && !$has_c10) {
    $libs =~ s/(?:^|\s)-lc10\b//g;
    $libs =~ s/^\s+//;
  }
  return $libs;
}

my $cflags   = Alien::LibTorch->cflags // '';
my $libs     = _resolve_torch_libs(Alien::LibTorch->libs);
my $guess    = ExtUtils::CppGuess->new;
my %cpp_opts = $guess->makemaker_options;
my $cxx      = $guess->compiler_command || 'g++';
my $cxxflags = ($cpp_opts{CCFLAGS} // '') . ' -std=c++20';

WriteMakefile(
  NAME          => 'PDL::ML::Engine::LibTorch',
  DISTNAME      => 'PDL-ML-Engine-LibTorch',
  VERSION_FROM  => 'lib/PDL/ML/Engine/LibTorch.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Engine/LibTorch.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => { 'Alien::LibTorch' => '0.003', 'ExtUtils::CppGuess' => '0.26', 'PDL' => '2.093' },
  PREREQ_PM     => { 'Alien::LibTorch' => '0.003', 'PDL' => '2.093' },
  INC           => '-I. ' . PDL::Core::Dev::PDL_INCLUDE() . ' ' . $cflags,
  LIBS          => [ $libs . ' ' . ($guess->linker_flags || '-lstdc++') ],
  XS            => { 'LibTorch.xs' => 'LibTorch.c' },
  OBJECT        => 'LibTorch$(OBJ_EXT) libtorch_bridge$(OBJ_EXT)',
  clean         => { FILES => '*.o LibTorch.c LibTorch.bs' },
  META_MERGE    => {
    'meta-spec' => { version => 2 },
    resources   => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Engine-LibTorch.git', web => 'https://github.com/PDLPorters/PDL-ML-Engine-LibTorch' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Engine-LibTorch/issues' },
    },
  },
);

package MY;
sub postamble {
  return <<"MAKE";
libtorch_bridge\$(OBJ_EXT): libtorch_bridge.cc libtorch_bridge.h
\t$cxx $cxxflags -O2 -fPIC $cflags -I. -c libtorch_bridge.cc -o libtorch_bridge\$(OBJ_EXT)
MAKE
}
