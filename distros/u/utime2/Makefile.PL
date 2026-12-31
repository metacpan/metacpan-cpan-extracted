use 5.016003;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

# CPAN Testers recognize this message

die ("OS unsupported\n") if ($^O eq 'MSWin32');

&WriteMakefile
(
  NAME               => 'utime2',
  AUTHOR             => 'Philippe Marguinaud <pmarguinaud@hotmail.com>',
  VERSION_FROM       => 'lib/utime2.pm',
  ABSTRACT           => 'Set the access and modification times of a file, with fractions of a second',
  LICENSE            => 'perl_5',
  MIN_PERL_VERSION   => '5.016003',
  CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
  TEST_REQUIRES      =>
  {
    'Errno'       => 0,
    'File::Temp'  => 0,
    'POSIX'       => 0,
    'Test::More'  => '0.88',
    'Time::HiRes' => 0,
  },
  PREREQ_PM          =>
  {
    'Exporter'   => 0,
    'XSLoader'   => 0,
  },
  META_MERGE         =>
  {
    'meta-spec' => { version => 2 },
    resources   =>
    {
      homepage   => 'https://github.com/pmarguinaud/utime2',
      repository =>
      {
        type => 'git',
        url  => 'https://github.com/pmarguinaud/utime2.git',
        web  => 'https://github.com/pmarguinaud/utime2',
      },
      bugtracker =>
      {
        web => 'https://github.com/pmarguinaud/utime2/issues',
      },
    },
  },
);
