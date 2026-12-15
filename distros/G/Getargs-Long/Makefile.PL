#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'Getargs::Long',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'lib/Getargs/Long.pm',
  ABSTRACT_FROM    => 'lib/Getargs/Long.pm',
  LICENSE          => 'perl_5',
  MIN_PERL_VERSION => '5.008001',

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
  },

  PREREQ_PM => {
    'Carp'         => 0,
    'Exporter'     => 0,
    'Scalar::Util' => 0,
    'Storable'     => 0,
  },

  TEST_REQUIRES => {
    'Test::More' => 0,
  },

  META_MERGE => {
    'meta-spec' => { version => 2 },
    prereqs => {
      develop => {
        requires => {
          'Test::CPAN::Changes' => '0.4',
          'Test::Perl::Critic'  => 0,
          'Test::Pod'           => '1.41',
          'Test::Pod::Coverage' => '1.08',
        },
      },
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/coppit/getargs-long.git',
        web  => 'https://github.com/coppit/getargs-long',
      },
      bugtracker => {
        web => 'https://github.com/coppit/getargs-long/issues',
      },
    },
  },

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES => 'Getargs-Long-*' },
);

package MY;

# Make CPAN Testers reports show every test's output, so that failures can be
# diagnosed from the report alone.
sub test_via_harness {
  my ($self, $perl, $tests) = @_;

  my $command = $self->SUPER::test_via_harness($perl, $tests);
  $command =~ s/\$\(TEST_VERBOSE\)/1/ if $ENV{AUTOMATED_TESTING};

  return $command;
}
