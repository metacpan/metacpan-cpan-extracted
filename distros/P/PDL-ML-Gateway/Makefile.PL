use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
  NAME          => 'PDL::ML::Gateway',
  DISTNAME      => 'PDL-ML-Gateway',
  VERSION_FROM  => 'lib/PDL/ML/Gateway.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Gateway.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  PREREQ_PM     => { 'Mojolicious' => '9.0', 'JSON::PP' => 0 },
  TEST_REQUIRES => { 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Gateway.git', web => 'https://github.com/PDLPorters/PDL-ML-Gateway' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Gateway/issues' },
    },
  },
);
