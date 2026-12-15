#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'Benchmark::Timer',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'lib/Benchmark/Timer.pm',
  ABSTRACT_FROM    => 'lib/Benchmark/Timer.pm',
  LICENSE          => 'gpl_2',
  MIN_PERL_VERSION => '5.008001',

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
  },

  PREREQ_PM => {
    'Carp'        => 0,
    'Exporter'    => 0,
    'List::Util'  => 0,
    'Time::HiRes' => 0,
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
      runtime => {
        recommends => {
          # Needed only for confidence and error, and for Benchmark::Timer::Compare
          'Statistics::Distributions' => '1.02',
        },
      },
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/coppit/benchmark-timer.git',
        web  => 'https://github.com/coppit/benchmark-timer',
      },
      bugtracker => {
        web => 'https://github.com/coppit/benchmark-timer/issues',
      },
    },
    no_index => {
      file => ['delta.pl'],
    },
  },

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES => 'Benchmark-Timer-*' },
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
