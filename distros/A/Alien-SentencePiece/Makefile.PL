use strict;
use warnings;
use ExtUtils::MakeMaker;
use Alien::Build::MM;

my $abmm = Alien::Build::MM->new;

WriteMakefile($abmm->mm_args(
  ABSTRACT_FROM => 'lib/Alien/SentencePiece.pm',
  DISTNAME      => 'Alien-SentencePiece',
  NAME          => 'Alien::SentencePiece',
  VERSION_FROM  => 'lib/Alien/SentencePiece.pm',
  AUTHOR        => 'C.J. Collier <cjac@google.com>',
  LICENSE       => 'perl_5',
  CONFIGURE_REQUIRES => {
    'Alien::Build::MM'    => '0.32',
    'ExtUtils::MakeMaker' => '6.52',
  },
  BUILD_REQUIRES => {
    'Alien::Build::MM' => '0.32',
  },
  PREREQ_PM => {
    'Alien::Base' => '0.038',
  },
  TEST_REQUIRES => {
    'Test::Alien' => 0,
    'Test::More'  => '0.96',
  },
  META_MERGE => {
    'meta-spec' => { version => 2 },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/PDLPorters/Alien-SentencePiece.git',
        web  => 'https://github.com/PDLPorters/Alien-SentencePiece',
      },
      bugtracker => {
        web => 'https://github.com/PDLPorters/Alien-SentencePiece/issues',
      },
    },
  },
));

sub MY::postamble {
  $abmm->mm_postamble;
}
