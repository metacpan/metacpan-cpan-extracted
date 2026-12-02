use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
  NAME          => 'PDL::ML::Quantize',
  DISTNAME      => 'PDL-ML-Quantize',
  VERSION_FROM  => 'lib/PDL/ML/Quantize.pm',
  ABSTRACT_FROM => 'lib/PDL/ML/Quantize.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  PREREQ_PM     => { 'PDL' => '2.080' },
  TEST_REQUIRES => { 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Quantize.git', web => 'https://github.com/PDLPorters/PDL-ML-Quantize' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Quantize/issues' },
    },
  },
);
