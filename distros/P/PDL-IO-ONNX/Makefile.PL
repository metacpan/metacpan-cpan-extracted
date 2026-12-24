use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

WriteMakefile(
  NAME          => 'PDL::IO::ONNX',
  DISTNAME      => 'PDL-IO-ONNX',
  VERSION_FROM  => 'lib/PDL/IO/ONNX.pm',
  ABSTRACT_FROM => 'lib/PDL/IO/ONNX.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  MIN_PERL_VERSION => '5.016',
  CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.52',
        'PDL'                 => '2.093',
    },
    PREREQ_PM     => { 'PDL' => '2.093' },
  TEST_REQUIRES => { 'Test::More' => '0.96' },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-IO-ONNX.git', web => 'https://github.com/PDLPorters/PDL-IO-ONNX' },
      bugtracker => { web => 'https://github.com/PDLPorters/PDL-IO-ONNX/issues' },
    },
  },
);

{
    package MY;
    sub postamble {
        return PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '';
    }
}
