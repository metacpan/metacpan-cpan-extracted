use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

# /proc and ALSA are used

die ("OS unsupported: platine runs on Linux only\n") unless ($^O eq 'linux');

&WriteMakefile
(
  NAME               => 'App::Platine',
  VERSION_FROM       => 'lib/App/Platine.pm',
  ABSTRACT_FROM      => 'lib/App/Platine.pm',
  AUTHOR             => 'Philippe Marguinaud <pmarguinaud@hotmail.com>',
  LICENSE            => 'perl_5',
  MIN_PERL_VERSION   => '5.014',
  EXE_FILES          => ['bin/platine'],
  CONFIGURE_REQUIRES => {'ExtUtils::MakeMaker' => '6.64'},
  TEST_REQUIRES      => {map { ($_, 0) } qw (File::Temp HTTP::Tiny IO::Socket::INET Test::More)},
  PREREQ_PM          =>
  {
    'HTTP::Server::Simple' => '0.44',
    'JSON::PP'             => '2.0',
    map { ($_, 0) } qw (CGI Cwd Digest::MD5 Digest::SHA Encode File::Basename File::Path File::Spec FileHandle Getopt::Long IO::Select
                        IO::Socket::UNIX List::Util MP3::Info POSIX Socket Time::HiRes Unicode::Normalize),
  },
  META_MERGE         =>
  {
    'meta-spec' => {version => 2},
    no_index    => {namespace => ['Platine'], package => ['Platine'], directory => ['t']},
    resources   =>
    {
      repository => {type => 'git', url => 'https://github.com/pmarguinaud/platine.git', web => 'https://github.com/pmarguinaud/platine'},
      bugtracker => {web => 'https://github.com/pmarguinaud/platine/issues'},
    },
  },
);
