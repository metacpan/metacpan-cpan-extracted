use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use Alien::LibTorch;
use PDL::Core::Dev;

my $cflags   = Alien::LibTorch->cflags // '';
my $libs     = Alien::LibTorch->libs   // '-ltorch -ltorch_cpu -lc10';
my $guess    = ExtUtils::CppGuess->new;
my %cpp_opts = $guess->makemaker_options;
my $cxx      = $guess->compiler_command || 'g++';
my $cxxflags = ($cpp_opts{CCFLAGS} // '') . ' -std=c++17';

WriteMakefile(
  NAME          => 'PDL::ML::Engine::LibTorch',
  DISTNAME      => 'PDL-ML-Engine-LibTorch',
  VERSION_FROM  => 'lib/PDL/ML/Engine/LibTorch.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Engine/LibTorch.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => { 'Alien::LibTorch' => '0.01', 'ExtUtils::CppGuess' => '0.26', 'PDL' => '2.093' },
  PREREQ_PM     => { 'PDL' => '2.093' },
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
