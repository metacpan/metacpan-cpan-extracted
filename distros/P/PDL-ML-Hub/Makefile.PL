use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
  NAME          => 'PDL::ML::Hub',
  DISTNAME      => 'PDL-ML-Hub',
  VERSION_FROM  => 'lib/PDL/ML/Hub.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Hub.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM     => { 'JSON::PP' => 0, 'HTTP::Tiny' => 0 },
  TEST_REQUIRES => { 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Hub.git', web => 'https://github.com/PDLPorters/PDL-ML-Hub' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Hub/issues' },
    },
  },
);

{
    package MY;
    sub postamble {
        return eval { require PDL::Core::Dev; PDL::Core::Dev->can('pdldoc_add') }
            ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
