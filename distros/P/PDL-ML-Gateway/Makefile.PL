use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
  NAME          => 'PDL::ML::Gateway',
  VERSION_FROM  => 'lib/PDL/ML/Gateway.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Gateway.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM     => {
        'Digest::SHA' => 0,
        'HTTP::Tiny'  => 0,
        'JSON::PP'    => 0,
        'List::Util'  => 0,
        'Mojolicious' => '9.0',
    },
  TEST_REQUIRES => { 'PDL' => '2.093', 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Gateway.git', web => 'https://github.com/PDLPorters/PDL-ML-Gateway' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Gateway/issues' },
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
