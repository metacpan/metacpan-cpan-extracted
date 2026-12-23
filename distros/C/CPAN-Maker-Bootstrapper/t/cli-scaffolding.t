#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(abs_path getcwd);
use English qw(-no_match_vars);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;

########################################################################
sub write_file {
########################################################################
  my ( $file, $content ) = @_;

  open my $fh, '>', $file
    or die "$file: $ERRNO";

  print {$fh} $content;
  close $fh
    or die "$file: $ERRNO";

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or die "$file: $ERRNO";

  local $INPUT_RECORD_SEPARATOR;
  my $content = <$fh>;
  close $fh;

  return $content // q{};
}

########################################################################
sub source_file {
########################################################################
  my (@paths) = @_;

  foreach my $file (@paths) {
    return abs_path($file)
      if -f $file;
  }

  BAIL_OUT( sprintf 'Cannot locate %s', join ' or ', @paths );
}

my $makefile = source_file(qw(Makefile.txt share/Makefile.txt));
my $perl_mk  = source_file(qw(.includes/perl.mk share/perl.mk share/.includes/perl.mk perl.mk));
my $test_mk  = source_file(qw(.includes/test.mk share/test.mk share/.includes/test.mk test.mk));
my $stub     = source_file(qw(share/cli-module.pm.tmpl share/share/cli-module.pm.tmpl cli-module.pm.tmpl));
my $test     = source_file(qw(share/test.t.tmpl share/share/test.t.tmpl test.t.tmpl));

my $cwd = getcwd();
my $dir = tempdir( CLEANUP => 1 );

chdir $dir
  or die "$dir: $ERRNO";

make_path(qw(lib bin t .includes share mock/File));

foreach my $pair ( [ $makefile, 'Makefile' ], [ $perl_mk, '.includes/perl.mk' ], [ $test_mk, '.includes/test.mk' ],
  [ $perl_mk, 'share/perl.mk' ], [ $test_mk, 'share/test.mk' ], [ $stub, 'share/class-module.pm.tmpl' ],
  [ $test, 'test.t.tmpl' ] ) {
  copy( @{$pair} )
    or die "$pair->[0]: $ERRNO";
}

write_file( 'mock/File/ShareDir.pm', <<'MODULE' );
package File::ShareDir;
use Exporter 'import';
our @EXPORT_OK = qw(dist_file);
sub dist_file { return "$ENV{FIXTURE_SHARE}/$_[1]" }
1;
MODULE

local $ENV{FIXTURE_SHARE} = "$dir/share";
local $ENV{PERL5LIB} = "$dir/mock";

write_file( 'config.mk', q{} );
write_file( 'build-config.mk', <<"MAKEFILE" );
MODULE_NAME := My::Project
MODULE_PATH := lib/My/Project.pm
PROJECT_NAME := My-Project
UNIT_TEST_NAME := t/00-my-project.t
BOOTSTRAPPER_DIST_DIR := $dir/share
BOOTSTRAPPER := $EXECUTABLE_NAME $dir/mock-bootstrapper.pl
SCANDEPS := $EXECUTABLE_NAME $dir/mock-scanner.pl
MAKEFILE

write_file( 'buildspec.yml.tmpl', q{} );
write_file( 'buildspec.yml', "pm-module: My::Project\n" );
write_file( 'extra-files', q{} );
write_file( 'extra-files.mk', q{} );

# Use the actual Makefile's template and scanner recipes. The mock
# scanner records the input it receives and checks that files exist.
write_file( 'mock-bootstrapper.pl', <<'MOCK' );
use strict;
use warnings;

my ( $command, $source ) = @ARGV;

if ( $command eq 'create-deps' ) {
  exit 0;
}

die "unexpected command: $command"
  if $command ne 'resolve-vars';

open my $fh, '<', $source or die "$source: $!";
local $/;
my $content = <$fh>;
$content =~ s/\@MODULE_NAME\@/My::Project/g;
$content =~ s/\@PACKAGE_VERSION\@/1.0.0/g;
print $content;
MOCK

write_file( 'mock-scanner.pl', <<'MOCK' );
use strict;
use warnings;

my %options;
while (@ARGV) {
  my $arg = shift @ARGV;
  if ( $arg =~ /^--(?:file-list|(?:requires|recommends|suggests)-file)$/ ) {
    $options{$arg} = shift @ARGV;
  }
}

open my $fh, '<', $options{'--file-list'} or die $!;
my @files = <$fh>;
chomp @files;
close $fh;

my %requires;
for my $file (@files) {
  die "missing scan input: $file" if !-f $file;
  open my $source, '<', $file or die $!;
  while ( my $line = <$source> ) {
    if ( $line =~ /^use (CLI::Simple|Log::Log4perl|Test::More)(?:\s|;)/ ) {
      $requires{$1} = 1;
    }
  }
  close $source;
}

for my $kind (qw(requires recommends suggests)) {
  my $output = $options{"--$kind-file"};
  next if !$output;
  open my $out, '>', $output or die $!;
  if ( $kind eq 'requires' ) {
    print {$out} "$_ 0\n" for sort keys %requires;
  }
  close $out;
}
MOCK

subtest 'first dependency scan' => sub {
  ok !-e 'lib/My/Project.pm.in', 'primary module does not yet exist';
  ok !-e 't/00-my-project.t', 'unit test does not yet exist';

  is system( 'make', '-s', "STUB=$stub", "BOOTSTRAPPER_DIST_DIR=$dir/share", 'SCAN=on', 'requires.raw', 'test-requires.raw' ), 0,
    'scan of new project succeeds';

  ok -f 'lib/My/Project.pm.in', 'CLI stub generated before scanning';
  ok -f 't/00-my-project.t', 'unit test generated before scanning';
  like read_file('lib/My/Project.pm.in'), qr/^package\s+My::Project;/xsm, 'module name resolved';
  like read_file('requires.raw'), qr/^CLI::Simple\s+0$/xsm, 'CLI dependency discovered';
  like read_file('requires.raw'), qr/^Log::Log4perl\s+0$/xsm, 'logger dependency discovered';
  like read_file('test-requires.raw'), qr/^Test::More\s+undef$/xsm, 'unit test dependency discovered';

  done_testing;
};

chdir $cwd
  or die "$cwd: $ERRNO";

done_testing;

1;
