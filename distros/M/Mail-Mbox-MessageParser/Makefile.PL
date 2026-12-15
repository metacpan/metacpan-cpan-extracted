#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;

WriteMakefile(
  NAME             => 'Mail::Mbox::MessageParser',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'lib/Mail/Mbox/MessageParser.pm',
  ABSTRACT_FROM    => 'lib/Mail/Mbox/MessageParser.pm',
  LICENSE          => 'gpl_2',
  MIN_PERL_VERSION => '5.008001',

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
  },

  PREREQ_PM => {
    'Carp'              => 0,
    'Cwd'               => 0,
    'Digest::MD5'       => 0,
    'File::Path'        => 0,
    'File::Spec'        => 0,
    'File::Temp'        => 0,
    # Perl's own ungetc is used from 5.10 on
    ($] < 5.010 ? ('FileHandle::Unget' => 0) : ()),
    'POSIX'             => 0,
    'Scalar::Util'      => 0,
    'Storable'          => 0,
  },

  TEST_REQUIRES => {
    'File::Path' => '2.08',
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
    },
    resources => {
      repository => {
        type => 'git',
        url  => 'https://github.com/coppit/mail-mbox-messageparser.git',
        web  => 'https://github.com/coppit/mail-mbox-messageparser',
      },
      bugtracker => {
        web => 'https://github.com/coppit/mail-mbox-messageparser/issues',
      },
    },
  },

  # Don't process the old directory
  NORECURS => 1,

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES => 'Mail-Mbox-MessageParser-*' },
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

# "make testspeed" compares the speed of the implementations
sub postamble {
  return <<'EOF';
testspeed :: pure_all
	PERL_DL_NONLAZY=1 $(FULLPERLRUN) "-I$(INST_LIB)" "-I$(INST_ARCHLIB)" t/speed.pl
EOF
}
