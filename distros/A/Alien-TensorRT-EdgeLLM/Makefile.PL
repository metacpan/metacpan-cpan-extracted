use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::Build::MM;

my $abmm = Alien::Build::MM->new;
WriteMakefile($abmm->mm_args(
  ABSTRACT_FROM => 'lib/Alien/TensorRT/EdgeLLM.pm',
  DISTNAME      => 'Alien-TensorRT-EdgeLLM',
  NAME          => 'Alien::TensorRT::EdgeLLM',
  VERSION_FROM  => 'lib/Alien/TensorRT/EdgeLLM.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => { 'Alien::Build::MM' => '0.32', 'ExtUtils::MakeMaker' => '6.52' },
  BUILD_REQUIRES     => { 'Alien::Build::MM' => '0.32' },
  PREREQ_PM          => { 'Alien::Base' => '0.038' },
  TEST_REQUIRES      => { 'Test::Alien' => 0, 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/Alien-TensorRT-EdgeLLM.git', web => 'https://github.com/PDLPorters/Alien-TensorRT-EdgeLLM' },
      bugtracker => { web => 'https://github.com/PDLPorters/Alien-TensorRT-EdgeLLM/issues' },
    },
  },
));
sub MY::postamble { $abmm->mm_postamble }
