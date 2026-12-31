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
  my ($found_dir, $has_c10, $has_cuda);
  for my $d (@probe_dirs) {
    next unless defined($d) && -d $d;
    my $c10 = glob(File::Spec->catfile($d, 'libc10.*'))
           || glob(File::Spec->catfile($d, 'c10.lib'));
    my $cpu = glob(File::Spec->catfile($d, 'libtorch_cpu.*'))
           || glob(File::Spec->catfile($d, 'torch_cpu.lib'));
    my $cuda = glob(File::Spec->catfile($d, 'libtorch_cuda.*'))
            || glob(File::Spec->catfile($d, 'torch_cuda.lib'));
    if ($c10 || $cpu) {
      $found_dir = $d;
      $has_c10   = $c10 ? 1 : 0;
      $has_cuda  = $cuda ? 1 : 0;
      last;
    }
  }
  if ($found_dir && !grep { $_ eq $found_dir } @lib_dirs) {
    my $rpath = $^O eq 'MSWin32' ? '' : "-Wl,-rpath,$found_dir ";
    $libs = "-L$found_dir ${rpath}$libs";
  }
  if ($has_cuda && $libs !~ /-ltorch_cuda\b/) {
    $libs .= ($^O eq 'linux' ? ' -Wl,--no-as-needed -ltorch_cuda -Wl,--as-needed' : ' -ltorch_cuda');
  }
  if (defined($has_c10) && !$has_c10) {
    $libs =~ s/(?:^|\s)-lc10\b//g;
    $libs =~ s/^\s+//;
  }
  return $libs;
}

sub _find_vcvars64 {
  return $ENV{VCVARS64} if $ENV{VCVARS64} && -f $ENV{VCVARS64};
  my @cands = (
    'C:/BuildTools/VC/Auxiliary/Build/vcvars64.bat',
    glob('C:/Program Files/Microsoft Visual Studio/2022/*/VC/Auxiliary/Build/vcvars64.bat'),
    glob('C:/Program Files (x86)/Microsoft Visual Studio/2022/*/VC/Auxiliary/Build/vcvars64.bat'),
    glob('C:/Program Files/Microsoft Visual Studio/18/*/VC/Auxiliary/Build/vcvars64.bat'),
  );
  for my $p (@cands) {
    return $p if defined $p && -f $p;
  }
  return;
}

my $cflags   = Alien::LibTorch->cflags // '';
my $libs     = _resolve_torch_libs(Alien::LibTorch->libs);
my $guess    = ExtUtils::CppGuess->new;
my %cpp_opts = $guess->makemaker_options;
my $cxx      = $guess->compiler_command || 'g++';
my $cxxflags = ($cpp_opts{CCFLAGS} // '') . ' -std=c++20';

my $win_msvc_bridge = 0;
my ($vcvars64, $win_bridge_dll, $win_inc_flags, $win_lib_dir, $win_lib_files, $win_cuda_inc_flag);
if ($^O eq 'MSWin32' && $cxx !~ /\bcl(?:\.exe)?\z/i) {
  $vcvars64 = _find_vcvars64();
  if ($vcvars64) {
    $win_msvc_bridge = 1;
    $win_bridge_dll  = 'blib/arch/auto/PDL/ML/Engine/LibTorch/pdl_libtorch_bridge.dll';
    my @incs = ($cflags =~ /-I(\S+)/g);
    $win_inc_flags = join(' ', map { qq{/I"$_"} } @incs);
    ($win_lib_dir) = ($libs =~ /-L(\S+)/g);
    $win_lib_dir //= ($ENV{LIBTORCH_DIR} ? File::Spec->catdir($ENV{LIBTORCH_DIR}, 'lib') : '');
    my @lfiles;
    for my $base (qw(torch torch_cpu c10 torch_cuda c10_cuda)) {
      push @lfiles, "${base}.lib" if -f File::Spec->catfile($win_lib_dir, "${base}.lib");
    }
    $win_lib_files = join(' ', @lfiles);
    # Prevent MSVC linker from dead-stripping torch_cuda.dll when no CUDA kernel is directly called
    $win_cuda_inc_flag = (-f File::Spec->catfile($win_lib_dir, 'torch_cuda.lib'))
      ? '/INCLUDE:?warp_size@cuda@at@@YAHXZ'
      : '';
  }
}

WriteMakefile(
  NAME          => 'PDL::ML::Engine::LibTorch',
  DISTNAME      => 'PDL-ML-Engine-LibTorch',
  VERSION_FROM  => 'lib/PDL/ML/Engine/LibTorch.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Engine/LibTorch.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => { 'Alien::LibTorch' => '0.003', 'ExtUtils::CppGuess' => '0.26', 'PDL' => '2.093' },
  PREREQ_PM     => { 'Alien::LibTorch' => '0.003', 'PDL' => '2.093', 'PDL::ML' => '0.008' },
  INC           => $win_msvc_bridge
                     ? ('-I. ' . PDL::Core::Dev::PDL_INCLUDE())
                     : ('-I. ' . PDL::Core::Dev::PDL_INCLUDE() . ' ' . $cflags),
  LIBS          => $win_msvc_bridge
                     ? ['']
                     : [ $libs . ' ' . ($guess->linker_flags || '-lstdc++') ],
  ($win_msvc_bridge ? (dynamic_lib => { OTHERLDFLAGS => $win_bridge_dll }) : ()),
  XS            => { 'LibTorch.xs' => 'LibTorch.c' },
  OBJECT        => $win_msvc_bridge ? 'LibTorch$(OBJ_EXT)' : 'LibTorch$(OBJ_EXT) libtorch_bridge$(OBJ_EXT)',
  clean         => { FILES => '*.o *.obj *.exp *.lib LibTorch.c LibTorch.bs' },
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
  my $pdldoc = PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
  if ($win_msvc_bridge) {
    (my $vc_win  = $vcvars64)       =~ s{/}{\\}g;
    (my $dll_win = $win_bridge_dll) =~ s{/}{\\}g;
    (my $ld_win  = $win_lib_dir)    =~ s{/}{\\}g;
    open my $bfh, '>', '_build_libtorch_bridge.bat'
      or die "Cannot write _build_libtorch_bridge.bat: $!\n";
    print {$bfh} "\@echo off\r\n";
    print {$bfh} "call \"$vc_win\" >nul\r\n";
    print {$bfh} "if errorlevel 1 exit /b 1\r\n";
    print {$bfh} "cl /nologo /LD /O2 /EHsc /std:c++20 /MD /DPDL_TORCH_BRIDGE_EXPORTS /I. $win_inc_flags libtorch_bridge.cc /link /LIBPATH:\"$ld_win\" $win_lib_files $win_cuda_inc_flag /OUT:\"$dll_win\"\r\n";
    close $bfh;
    return $pdldoc . <<"MAKE";
$win_bridge_dll: libtorch_bridge.cc libtorch_bridge.h _build_libtorch_bridge.bat
\t\$(NOECHO) \$(MKPATH) blib/arch/auto/PDL/ML/Engine/LibTorch
\tcmd /c _build_libtorch_bridge.bat

\$(INST_DYNAMIC): $win_bridge_dll
MAKE
  }
  return $pdldoc . <<"MAKE";
libtorch_bridge\$(OBJ_EXT): libtorch_bridge.cc libtorch_bridge.h
\t$cxx $cxxflags -O2 -fPIC $cflags -I. -c libtorch_bridge.cc -o libtorch_bridge\$(OBJ_EXT)
MAKE
}
