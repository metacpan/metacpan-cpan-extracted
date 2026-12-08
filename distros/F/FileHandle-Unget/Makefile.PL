#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'FileHandle::Unget',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'lib/FileHandle/Unget.pm',
  ABSTRACT_FROM    => 'lib/FileHandle/Unget.pm',
  LICENSE          => 'gpl_2',
  MIN_PERL_VERSION => '5.008001',

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
  },

  PREREQ_PM => {
    'Scalar::Util' => '1.14',
  },

  TEST_REQUIRES => {
    'File::Spec::Functions' => 0,
    'Test::More'            => 0,
  },

  META_MERGE => {
    'meta-spec' => { version => 2 },
    prereqs => {
      develop => {
        requires => {
          'Test::CPAN::Changes' => '0.4',
          'Test::Perl::Critic'  => 0,
          'Test::Pod'           => '1.41',
        },
      },
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/coppit/filehandle-unget.git',
        web  => 'https://github.com/coppit/filehandle-unget',
      },
      bugtracker => {
        web => 'https://github.com/coppit/filehandle-unget/issues',
      },
    },
  },

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES => 'FileHandle-Unget-*' },
);

# Make CPAN Testers reports show every test's output, so that failures can be
# diagnosed from the report alone.
package MY;

sub test_via_harness {
  my ($self, $perl, $tests) = @_;

  my $command = $self->SUPER::test_via_harness($perl, $tests);
  $command =~ s/\$\(TEST_VERBOSE\)/1/ if $ENV{AUTOMATED_TESTING};

  return $command;
}
