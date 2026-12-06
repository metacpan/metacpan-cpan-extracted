#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process forking tests
#  Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
# forking tests of Data::Tools::Process: fork_exec_cmd(), stale pidfile with a
# forked dead pid, pidfile_kill_and_remove() of a forked child
use strict;
# forking/manual test, MANIFEST ships it but it must never run from
# CPAN clients or automated testing, only by hand
BEGIN
  {
  if( grep { $ENV{ $_ } } qw( AUTOMATED_TESTING NONINTERACTIVE_TESTING PERL_MM_USE_DEFAULT
                              PERL5_CPAN_IS_RUNNING PERL5_CPANPLUS_IS_RUNNING PERL5_CPANM_IS_RUNNING ) )
    {
    print "1..0 # SKIP forking/manual test, run by hand only\n";
    exit 0;
    }
  }
use lib 'lib', '../lib';
use Test::More;
use POSIX qw( WNOHANG );
use File::Temp qw( tempdir );
use Data::Tools;
use Data::Tools::Process;

my $TMP = tempdir( 'data-tools-tt1-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
my $PIDFILE = "$TMP/test.pid";

##############################################################################
# fork_exec_cmd()
##############################################################################

my $marker = "$TMP/forked.txt";
my $pid = fork_exec_cmd( "echo forked > '$marker'" );

ok( defined $pid, 'fork_exec_cmd() returns a pid' );
cmp_ok( $pid, '>', 0, 'fork_exec_cmd() returns the child pid to the parent' );

is( waitpid( $pid, 0 ), $pid, 'fork_exec_cmd() child is reapable' );
is( $?, 0, 'fork_exec_cmd() child exited cleanly' );
is( file_load( $marker ), "forked\n", 'fork_exec_cmd() actually ran the command' );

##############################################################################
# stale pidfile handling with a real dead pid
##############################################################################

# find a pid that is (almost certainly) not running: fork, reap, reuse its pid
my $dead = fork();
if( $dead == 0 ) { exit 0 }
waitpid( $dead, 0 );

file_save( $PIDFILE, $dead );
is( pidfile_create( $PIDFILE ), $dead,
    'pidfile_create() without STALE_CHECK reports the stale pid' );

file_save( $PIDFILE, $dead );
is( pidfile_create( $PIDFILE, STALE_CHECK => 1 ), undef,
    'pidfile_create() with STALE_CHECK takes over a stale pidfile' );
is( file_load( $PIDFILE ), $$, 'pidfile_create() with STALE_CHECK stored our pid' );
pidfile_remove( $PIDFILE );

##############################################################################
# pidfile_kill_and_remove() of a running child
##############################################################################

my $child = fork();
if( $child == 0 )
  {
  $SIG{ 'TERM' } = sub { exit 0 };
  sleep 30;
  exit 0;
  }

file_save( $PIDFILE, $child );
is( pidfile_kill_and_remove( $PIDFILE, 15 ), 1, 'pidfile_kill_and_remove() returns 1' );
ok( ! -e $PIDFILE, 'pidfile_kill_and_remove() removed the pidfile' );

# give the child a moment to act on the signal
my $reaped;
for ( 1 .. 50 )
  {
  $reaped = waitpid( $child, WNOHANG );
  last if $reaped == $child;
  select( undef, undef, undef, 0.1 );
  }
is( $reaped, $child, 'pidfile_kill_and_remove() signalled the process in the pidfile' );

##############################################################################

done_testing();
