use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;
use Alien::TensorRT;
use PDL::Core::Dev;

my $cflags   = Alien::TensorRT->cflags // '';
my $libs     = Alien::TensorRT->libs   // '-lnvinfer -lnvonnxparser -lcudart';
my $guess    = ExtUtils::CppGuess->new;
my %cpp_opts = $guess->makemaker_options;
my $cxx      = $guess->compiler_command || 'g++';
my $cxxflags = ($cpp_opts{CCFLAGS} // '') . ' -std=c++17';

WriteMakefile(
  NAME          => 'PDL::ML::Engine::TensorRT',
  DISTNAME      => 'PDL-ML-Engine-TensorRT',
  VERSION_FROM  => 'lib/PDL/ML/Engine/TensorRT.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Engine/TensorRT.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => { 'Alien::TensorRT' => '0.011', 'ExtUtils::CppGuess' => '0.26', 'PDL' => '2.093' },
  PREREQ_PM     => { 'PDL' => '2.093' },
  INC           => '-I. ' . PDL::Core::Dev::PDL_INCLUDE() . ' ' . $cflags,
  LIBS          => [ $libs . ' ' . ($guess->linker_flags || '-lstdc++') ],
  XS            => { 'TensorRT.xs' => 'TensorRT.c' },
  OBJECT        => 'TensorRT$(OBJ_EXT) trt_bridge$(OBJ_EXT)',
  clean         => { FILES => '*.o TensorRT.c TensorRT.bs' },
  META_MERGE    => {
    'meta-spec' => { version => 2 },
    resources   => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Engine-TensorRT.git', web => 'https://github.com/PDLPorters/PDL-ML-Engine-TensorRT' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Engine-TensorRT/issues' },
    },
  },
);

package MY;
sub postamble {
  return <<"MAKE";
trt_bridge\$(OBJ_EXT): trt_bridge.cc trt_bridge.h
\t$cxx $cxxflags -O2 -fPIC $cflags -I. -c trt_bridge.cc -o trt_bridge\$(OBJ_EXT)
MAKE
}
