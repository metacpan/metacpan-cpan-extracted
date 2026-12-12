#!/usr/bin/perl

use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;
use File::ShareDir::Install 0.06;

# yagg generates C++ code and builds it with GNU make and a Unix toolchain
if ($^O eq 'MSWin32')
{
  print "OS unsupported: yagg needs a Unix-like system. On Windows, use WSL\n" .
    "(Windows Subsystem for Linux).\n";
  exit 0;
}

# Create the grammar parsers with Parse::Yapp, as its yapp script would
{
  require Parse::Yapp;

  my %parsers = (
    'yagg::NonterminalParser' => ['etc/nonterminal_parser_grammar.yp',
      'lib/yagg/NonterminalParser.pm'],
    'yagg::TerminalParser' => ['etc/terminal_parser_grammar.yp',
      'lib/yagg/TerminalParser.pm'],
  );

  foreach my $class (sort keys %parsers)
  {
    my ($grammar, $module) = @{ $parsers{$class} };

    print "Creating $module from $grammar\n";

    my $parser = Parse::Yapp->new(inputfile => $grammar);

    open my $out, '>', $module or die "Can't write $module: $!\n";
    print $out $parser->Output(classname => $class);
    close $out or die "Can't write $module: $!\n";
  }
}

# Install the C++ code, makefile framework and templates in share/ as the
# dist's shared files, where File::ShareDir finds them
install_share dist => 'share';

my $version = MM->parse_version('yagg');

WriteMakefile(
  NAME             => 'yagg',
  DISTNAME         => 'yagg',
  AUTHOR           => 'David Coppit <david@coppit.org>',
  VERSION_FROM     => 'yagg',
  ABSTRACT_FROM    => 'yagg',
  LICENSE          => 'gpl_3',
  MIN_PERL_VERSION => '5.008001',
  EXE_FILES        => ['yagg', 'yagg_check'],

  CONFIGURE_REQUIRES => {
    'ExtUtils::MakeMaker' => '6.64',
    'File::ShareDir::Install' => '0.06',
    # Creates lib/yagg/NonterminalParser.pm and lib/yagg/TerminalParser.pm
    'Parse::Yapp'         => '1.05',
  },

  PREREQ_PM => {
    'Carp'                => 0,
    'Cwd'                 => 0,
    'Data::Dumper'        => 0,
    'File::Basename'      => 0,
    'File::Path'          => 0,
    'File::ShareDir'      => '1.00',
    'File::Spec'          => 0,
    'File::Temp'          => 0,
    'FileHandle'          => 0,
    'Getopt::Std'         => 0,
    'IPC::Cmd'            => 0,
    'IPC::Open3'          => 0,
    'Parse::Yapp::Driver' => '1.05',
    # Builds the parser's tables, to generate only the trees it builds
    'Parse::Yapp::Lalr'   => 0,     # no $VERSION; same dist as Driver
    'Text::Template'      => 0,
    'URI'                 => 0,
  },

  TEST_REQUIRES => {
    'Exporter'              => '5.57',
    'File::Copy'            => 0,
    'File::Find'            => 0,
    'File::Spec::Functions' => 0,
    'Test::More'            => 0,
  },

  META_MERGE => {
    'meta-spec' => { version => 2 },
    provides => {
      yagg => { file => 'yagg', version => $version },
    },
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
        url  => 'https://github.com/coppit/yagg.git',
        web  => 'https://github.com/coppit/yagg',
      },
      bugtracker => {
        web => 'https://github.com/coppit/yagg/issues',
      },
    },
  },

  # Don't process the old directory
  NORECURS => 1,

  dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
  clean => { FILES =>
    'yagg-* lib/yagg/NonterminalParser.pm lib/yagg/TerminalParser.pm' },
);

package MY;

use File::ShareDir::Install qw(postamble);

# Make CPAN Testers reports show every test's output, so that failures can be
# diagnosed from the report alone.
sub test_via_harness {
  my ($self, $perl, $tests) = @_;

  my $command = $self->SUPER::test_via_harness($perl, $tests);
  $command =~ s/\$\(TEST_VERBOSE\)/1/ if $ENV{AUTOMATED_TESTING};

  return $command;
}
