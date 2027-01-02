use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
  NAME          => 'PDL::ML::Serve',
  DISTNAME      => 'PDL-ML-Serve',
  VERSION_FROM  => 'lib/PDL/ML/Serve.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Serve.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM     => {
    'Digest::SHA' => 0,
    'JSON::PP'    => 0,
    'Mojolicious' => '9.0',
    'PDL'         => '2.093',
  },
  EXE_FILES     => [ 'bin/pdl-ml-openai-server' ],
  TEST_REQUIRES => { 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Serve.git', web => 'https://github.com/PDLPorters/PDL-ML-Serve' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Serve/issues' },
    },
  },
);

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
