#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process
#  Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
# install test, no forking: the forking tests are in tt/t1-data-tools-process-fork.pl
use strict;
use lib 'lib', '../lib';
use Test::More;
use File::Temp qw( tempdir );
use Cwd;
use Data::Tools;
use Data::Tools::Process;

ok( defined $Data::Tools::Process::VERSION, 'Data::Tools::Process loaded' );

my $TMP = tempdir( 'data-tools-t5-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

ok( defined &Data::Tools::Process::fork_exec_cmd, 'fork_exec_cmd() is available (forking test in tt/)' );

##############################################################################
# pidfile_create() / pidfile_remove()
##############################################################################

my $PIDFILE = "$TMP/test.pid";

is( pidfile_create( $PIDFILE ), undef, 'pidfile_create() returns undef when it created the pidfile' );
ok( -e $PIDFILE,                       'pidfile_create() created the file' );
is( file_load( $PIDFILE ), $$,         'pidfile_create() stored our pid' );

is( pidfile_create( $PIDFILE ), $$, 'pidfile_create() returns the running pid when pidfile exists' );

is( pidfile_remove( $PIDFILE ), undef, 'pidfile_remove() returns undef' );
ok( ! -e $PIDFILE,                     'pidfile_remove() removed the file' );

# pidfile_create() creates missing directories on the way
my $DEEP = "$TMP/deep/er/test.pid";
pidfile_create( $DEEP );
ok( -e $DEEP, 'pidfile_create() creates the pidfile path' );
pidfile_remove( $DEEP );

##############################################################################
# stale pidfile handling
##############################################################################

# a pid above any system pid limit is never running (no fork needed)
my $dead = 99_999_999;

file_save( $PIDFILE, $dead );
is( pidfile_create( $PIDFILE ), $dead,
    'pidfile_create() without STALE_CHECK reports the stale pid' );

file_save( $PIDFILE, $dead );
is( pidfile_create( $PIDFILE, STALE_CHECK => 1 ), undef,
    'pidfile_create() with STALE_CHECK takes over a stale pidfile' );
is( file_load( $PIDFILE ), $$, 'pidfile_create() with STALE_CHECK stored our pid' );
pidfile_remove( $PIDFILE );

# a pidfile holding garbage is considered stale too
file_save( $PIDFILE, 'not a pid' );
is( pidfile_create( $PIDFILE ), undef, 'pidfile_create() replaces a pidfile without a valid pid' );
pidfile_remove( $PIDFILE );

# a running process of another user (kill() fails with EPERM) is not stale,
# pid 1 always runs, as root kill() succeeds and it is running too
file_save( $PIDFILE, 1 );
is( pidfile_create( $PIDFILE, STALE_CHECK => 1 ), 1, 'pidfile_create() with STALE_CHECK does not take over a pidfile of a running process of another user' );
unlink( $PIDFILE );

# an unreadable pidfile is never taken over
SKIP:
  {
  file_save( $PIDFILE, $$ );
  chmod( 0000, $PIDFILE );
  skip( 'pidfile is still readable (running as root?)', 1 ) if open( my $fh, '<', $PIDFILE );
  is( pidfile_create( $PIDFILE, STALE_CHECK => 1 ), -1, 'pidfile_create() returns -1 for an unreadable pidfile' );
  }
chmod( 0600, $PIDFILE );
unlink( $PIDFILE );

##############################################################################
# pidfile_kill_and_remove()
##############################################################################

is( pidfile_kill_and_remove( "$TMP/no-such.pid" ), undef,
    'pidfile_kill_and_remove() returns undef for a missing pidfile' );

# signal 0 to a pid which never runs: no process is touched, no fork
file_save( $PIDFILE, $dead );
is( pidfile_kill_and_remove( $PIDFILE, 0 ), 1, 'pidfile_kill_and_remove() returns 1' );
ok( ! -e $PIDFILE, 'pidfile_kill_and_remove() removed the pidfile' );

file_save( $PIDFILE, 'not a pid' );
is( pidfile_kill_and_remove( $PIDFILE ), undef, 'pidfile_kill_and_remove() returns undef for a pidfile without a valid pid' );
unlink( $PIDFILE );

##############################################################################
# path_gone() / cwd_gone()
##############################################################################

ok( ! path_gone( $TMP ),            'path_gone() is false for existing directory' );
my $marker = "$TMP/file.txt"; file_save( $marker, 1 );
ok( ! path_gone( $marker ),         'path_gone() is false for existing file' );
ok(   path_gone( "$TMP/no-such" ),  'path_gone() is true for missing path' );
ok( ! cwd_gone(),                   'cwd_gone() is false for existing current directory' );

my $START_DIR = Cwd::getcwd();
my $GONE_DIR  = "$TMP/gone";
mkdir( $GONE_DIR ) or die "mkdir $GONE_DIR: $!\n";
chdir( $GONE_DIR ) or die "chdir $GONE_DIR: $!\n";
SKIP:
  {
  skip( 'cannot remove the current directory on this system', 2 ) unless rmdir( $GONE_DIR );
  ok( cwd_gone(),       'cwd_gone() is true for removed current directory' );
  ok( path_gone( '.' ), 'path_gone( "." ) is true for removed current directory' );
  }
chdir( $START_DIR ) or die "chdir $START_DIR: $!\n";
ok( ! cwd_gone(), 'cwd_gone() is false after leaving the removed directory' );

##############################################################################
# daemonize() is not exercised here -- it detaches the process and closes all
# file descriptors, which would take the test harness down with it
##############################################################################

ok( defined &Data::Tools::Process::daemonize, 'daemonize() is available' );

##############################################################################

done_testing();
