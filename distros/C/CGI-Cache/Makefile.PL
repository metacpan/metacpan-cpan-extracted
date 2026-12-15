#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'CGI::Cache',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'lib/CGI/Cache.pm',
  ABSTRACT_FROM    => 'lib/CGI/Cache.pm',
  LICENSE          => 'gpl_2',
  MIN_PERL_VERSION => '5.008001',

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
  },

  PREREQ_PM => {
    'Cache::Cache' => 0,
    'File::Spec'   => 0,
    'Scalar::Util' => 0,
    'Storable'     => 0,
    'Tie::Restore' => 0,
  },

  TEST_REQUIRES => {
    'File::Path' => 0,
    'Test::More' => 0,
  },

  META_MERGE => {
    'meta-spec' => { version => 2 },
    prereqs => {
      develop => {
        requires => {
          # For "make testspeed"
          'Benchmark::Timer'    => '0.7100',
          'Test::CPAN::Changes' => '0.4',
          'Test::Perl::Critic'  => 0,
          'Test::Pod'           => '1.41',
          'Test::Pod::Coverage' => '1.08',
        },
      },
      test => {
        recommends => {
          # t/cgi_carp.t runs only if CGI::Carp is installed
          'CGI::Carp' => 0,
        },
      },
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/coppit/cgi-cache.git',
        web  => 'https://github.com/coppit/cgi-cache',
      },
      bugtracker => {
        web => 'https://github.com/coppit/cgi-cache/issues',
      },
    },
  },

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES => 'CGI-Cache-*' },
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

# "make testspeed" measures how much caching speeds up a script
sub postamble {
  return <<'EOF';
testspeed :: pure_all
	PERL_DL_NONLAZY=1 $(FULLPERLRUN) "-I$(INST_LIB)" "-I$(INST_ARCHLIB)" t/speed.pl
EOF
}
