#!/usr/bin/env perl

use strict;
use warnings;

# A .pm file is created from its .pm.in file and is read-only. One that
# has no .pm.in file is yours, or was left behind.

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
    or die "$file: $OS_ERROR";

  print {$fh} $content;

  close $fh
    or die "$file: $OS_ERROR";

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or return;

  local $INPUT_RECORD_SEPARATOR = undef;

  return scalar <$fh>;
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

########################################################################
sub writable {
########################################################################
  my ($file) = @_;

  # not -w, which is always true for root
  return ( stat $file )[2] & oct '222' ? 1 : 0;
}

my $makefile = source_file(qw(Makefile.txt share/Makefile.txt));
my $perl_mk  = source_file(qw(.includes/perl.mk share/perl.mk share/.includes/perl.mk));

my $cwd = getcwd;
my $dir = tempdir( CLEANUP => 1 );

chdir $dir
  or die "$dir: $OS_ERROR";

make_path(qw(lib/My bin t .includes share));

copy( $makefile, 'Makefile' )          or die $OS_ERROR;
copy( $perl_mk,  '.includes/perl.mk' ) or die $OS_ERROR;
copy( $perl_mk,  'share/perl.mk' )     or die $OS_ERROR;

write_file( 'config.mk',      q{} );
write_file( 'buildspec.yml',  "pm-module: My::Project\n" );
write_file( 'extra-files',    q{} );
write_file( 'extra-files.mk', q{} );
write_file( 'deps.mk',        q{} );

my $config = <<"END_OF_MAKEFILE";
MODULE_NAME := My::Project
MODULE_PATH := lib/My/Project.pm
PROJECT_NAME := My-Project
UNIT_TEST_NAME := t/00-my-project.t
BOOTSTRAPPER := $EXECUTABLE_NAME $dir/bootstrapper.pl
PODEXTRACT := $EXECUTABLE_NAME $dir/podextract.pl
END_OF_MAKEFILE

write_file( 'bootstrapper.pl', <<'END_OF_SCRIPT' );
use strict;
use File::Copy;

my ( $command, %options ) = @ARGV;
exit 0 if $command ne 'resolve-vars';

open my $fh, '<', $options{'--file-list'} or die $!;

while ( my $file = <$fh> ) {
  chomp $file;
  copy( $file, $file =~ s/in\z/rendered/r ) or die $!;
}
END_OF_SCRIPT

write_file( 'podextract.pl', <<'END_OF_SCRIPT' );
use strict;
use File::Copy;

my %options = @ARGV;
copy( $options{'-i'}, $options{'-o'} ) or die "$options{'-o'}: $!";
END_OF_SCRIPT

delete local @ENV{qw(MAKEFLAGS MFLAGS MAKELEVEL MODULE_NAME POD)};

########################################################################
sub make {
########################################################################
  my (@args) = @_;

  # make clean removes it
  write_file( 'build-config.mk', $config );

  my $output = qx{make -s BOOTSTRAPPER_DIST_DIR=$dir/share SCAN=off @args 2>&1};

  return ( $CHILD_ERROR, $output );
}

my $pm = 'lib/My/Project.pm';

########################################################################
foreach my $pod ( q{}, 'extract', 'remove' ) {
########################################################################
  subtest "read-only, POD=$pod" => sub {
    write_file( "$pm.in", "# one\n" );
    unlink $pm;

    my ( $rc, $output ) = make( "POD=$pod", $pm );
    is( $rc, 0, 'created' ) or diag $output;
    ok( !writable($pm), 'read-only' );

    utime time - 10, time - 10, $pm, "$pm.rendered";
    write_file( "$pm.in", "# two\n" );

    ( $rc, $output ) = make( "POD=$pod", $pm );
    is( $rc,            0,         'created again' ) or diag $output;
    is( read_file($pm), "# two\n", 'has the change' );
    ok( !writable($pm), 'read-only' );

    ( $rc, $output ) = make('clean');
    is( $rc, 0, 'clean' ) or diag $output;
    ok( !-e $pm, 'removed' );
    unlike( $output, qr/WARNING/xsm, 'without a warning' );

    done_testing;
  };
}

########################################################################
subtest 'your module' => sub {
########################################################################
  write_file( 'lib/Mine.pm', "# mine\n" );

  my ( $rc, $output ) = make($pm);
  isnt( $rc, 0, 'the build stops' );
  like( $output, qr{lib/Mine[.]pm\shas\sno\slib/Mine[.]pm[.]in[.]\sIf\syou\swrote\sit,\srename}xsm, 'and says what to do' );

  ( $rc, $output ) = make('clean');
  is( $rc, 0, 'clean' ) or diag $output;
  is( read_file('lib/Mine.pm'), "# mine\n", 'does not remove it' );
  like( $output, qr{WARNING:\slib/Mine[.]pm\swas\snot\sremoved}xsm, 'and says so' );

  rename 'lib/Mine.pm', 'lib/Mine.pm.in';

  ( $rc, $output ) = make($pm);
  is( $rc, 0, 'renamed' ) or diag $output;

  done_testing;
};

########################################################################
subtest 'a module that was removed' => sub {
########################################################################
  my ( $rc, $output ) = make('lib/Mine.pm');
  is( $rc, 0, 'created' ) or diag $output;

  # git rm lib/Mine.pm.in
  unlink 'lib/Mine.pm.in';

  ( $rc, $output ) = make($pm);
  isnt( $rc, 0, 'the build stops' );
  like( $output, qr{lib/Mine[.]pm\swas\screated\sfrom\slib/Mine[.]pm[.]in,\swhich\sis\sgone}xsm, 'and says why' );

  ( $rc, $output ) = make('clean');
  is( $rc, 0, 'clean' ) or diag $output;
  ok( !-e 'lib/Mine.pm', 'removes it' );

  ( $rc, $output ) = make($pm);
  is( $rc, 0, 'the build runs' ) or diag $output;

  done_testing;
};

chdir $cwd;

done_testing;

1;
