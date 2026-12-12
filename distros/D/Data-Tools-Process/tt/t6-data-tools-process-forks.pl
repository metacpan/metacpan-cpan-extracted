#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process::Forks
#  Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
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

use POSIX;
use Time::HiRes qw( time );
use File::Temp qw( tempdir );
use Data::Tools;
use Data::Tools::Process::Forks;

ok( defined $Data::Tools::Process::Forks::VERSION, 'Data::Tools::Process::Forks loaded' );

my $TMP = tempdir( 'data-tools-t6-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

# clean state: no forks, no exits, default settings
sub clean
{
  forks_kill_all();
  forks_wait_all();
  forks_reset_state();
  forks_set_start_wait_to( 0 );
  forks_set_exits_max( undef );
}

# exits as "name=exit" strings, in recorded order
sub exits_str
{
  return join ',', map { "$_->[3]=$_->[1]" } @{ forks_exits() };
}

##############################################################################
# machine core count
##############################################################################

my $cores = Data::Tools::Process::Forks::__get_max_machine_core_count();
cmp_ok( $cores, '>', 0, '__get_max_machine_core_count() returns a positive count' );
is( Data::Tools::Process::Forks::__get_max_machine_core_count(), $cores, '__get_max_machine_core_count() returns the cached count again' );

##############################################################################
# empty state
##############################################################################

clean();
is( forks_count(), 0, 'forks_count() is zero with no forks running' );
is_deeply( [ forks_pids()  ], [], 'forks_pids() is empty with no forks running' );
is_deeply( forks_names(), {}, 'forks_names() is an empty hash with no forks running' );
is_deeply( forks_exits(), [], 'forks_exits() is an empty list at start' );
is( forks_wait_few(),    0, 'forks_wait_few() returns 0 with no children' );
is( forks_wait_few( 0 ), 0, 'forks_wait_few( 0 ) does not block with no children' );
is( forks_wait_all(),    0, 'forks_wait_all() returns 0 with no forks' );

##############################################################################
# forks_start_one() with a callback sub
##############################################################################

clean();
my $pid = forks_start_one( 'worker', 4, sub { file_save( "$TMP/worker.$$", 'done' ); return 0; } );

cmp_ok( $pid, '>', 0, 'forks_start_one() returns the child pid to the parent' );
is( forks_count(), 1, 'forks_count() sees the started fork' );
is_deeply( [ forks_pids() ], [ $pid ], 'forks_pids() lists the child pid' );
is_deeply( forks_names(), { worker => 1 }, 'forks_names() counts the fork name' );

is( forks_wait_all(), 1, 'forks_wait_all() returns the count of reaped forks' );
is( forks_count(), 0, 'forks_count() is zero after the fork was reaped' );
is_deeply( forks_exits(), [ [ $pid, 0, 0, 'worker' ] ], 'forks_exits() records [ pid, exit, signal, name ]' );
ok( -e "$TMP/worker.$pid", 'forks_start_one() ran the callback in the child' );

##############################################################################
# exit codes and arguments
##############################################################################

clean();
forks_start_one( 'three', 4, sub { return 3 } );
forks_start_one( 'arg',   4, sub { return $_[0] + $_[1] }, 5, 2 );
forks_start_one( 'big',   4, sub { return 257 } );
forks_wait_all();
my %ex = map { $_->[3] => $_->[1] } @{ forks_exits() };
is( $ex{ 'three' }, 3, 'child exits with the callback return value' );
is( $ex{ 'arg'   }, 7, 'forks_start_one() passes @args to the callback' );
is( $ex{ 'big'   }, 1, 'only the low 8 bits of the return value are kept' );

##############################################################################
# dying sub: child exits with 255 and never returns into the parent's code
##############################################################################

clean();
my $main_pid = $$;
eval { forks_start_one( 'dier', 4, sub { die "child died (expected by the test)\n" } ) };
if( $$ != $main_pid )
  {
  # child escaped into the parent's code, mark it and leave quietly
  file_save( "$TMP/escaped.$$", 1 );
  POSIX::_exit( 0 );
  }
forks_wait_all();
my ( $dpid, $dexit ) = @{ forks_exits()->[0] };
is( $dexit, 255, 'child exits with 255 when the sub dies' );
ok( ! -e "$TMP/escaped.$dpid", 'child of dying sub does not return into the parent code' );

##############################################################################
# $max special values
##############################################################################

clean();
is( forks_start_one( 'zero', 0,  sub { 0 } ), '0E0', 'forks_start_one() with $max 0 returns 0E0' );
is( forks_start_one( 'neg',  -5, sub { 0 } ), '0E0', 'forks_start_one() with $max below -1 returns 0E0' );
is( forks_count(), 0, 'forks_start_one() with $max below 1 does not fork' );
cmp_ok( forks_start_one( 'undef', undef, sub { 0 } ), '>', 0, 'forks_start_one() with undef $max forks (default 8)' );
cmp_ok( forks_start_one( 'cores', -1,    sub { 0 } ), '>', 0, 'forks_start_one() with $max -1 forks (core count)' );
forks_wait_all();

##############################################################################
# blocking slot wait (default): never exceeds max, never gives up
##############################################################################

clean();
my @pids;
my $over = 0;
for( 1 .. 6 )
  {
  push @pids, forks_start_one( undef, 2, sub { select( undef, undef, undef, 0.2 ); 0 } );
  $over++ if forks_count() > 2;
  }
is( scalar( grep { $_ eq '0E0' } @pids ), 0, 'forks_start_one() blocks instead of failing when at max' );
is( $over, 0, 'forks_start_one() never exceeds the max fork count' );
forks_wait_all();
is( scalar @{ forks_exits() }, 6, 'all forks recorded in forks_exits()' );

# no polling: a freed slot is used at once
clean();
my $t0 = time();
forks_start_one( "j$_", 2, sub { select( undef, undef, undef, 0.05 ); 0 } ) for 1 .. 20;
forks_wait_all();
cmp_ok( time() - $t0, '<', 3, 'blocking slot wait uses a freed slot at once (20 x 50ms jobs, max 2)' );

# negative start wait timeout is blocking too
clean();
forks_set_start_wait_to( -3 );
forks_start_one( 'first', 1, sub { sleep 1; 0 } );
cmp_ok( forks_start_one( 'second', 1, sub { 0 } ), '>', 0, 'forks_set_start_wait_to() negative value blocks like 0' );
forks_wait_all();

##############################################################################
# forks_set_max(): default max for undef $max
##############################################################################

clean();
forks_set_max( 1 );
forks_set_start_wait_to( 1 );
forks_start_one( 'one', undef, sub { sleep 5; 0 } );
is( forks_start_one( 'two', undef, sub { 0 } ), '0E0', 'forks_start_one() with undef $max uses the forks_set_max() default' );
is( forks_count(), 1, 'forks_set_max( 1 ) default allows one fork' );
forks_set_max( 8 );
clean();

##############################################################################
# slot wait timeout: returns 0E0, job not started
##############################################################################

clean();
forks_set_start_wait_to( 1 );
forks_start_one( 'long', 1, sub { sleep 10; 0 } );
$t0 = time();
my $fr = forks_start_one( 'late', 1, sub { 0 } );
my $took = time() - $t0;
is( $fr, '0E0', 'forks_start_one() returns 0E0 when the slot wait timeout is reached' );
cmp_ok( $took, '<', 3, 'forks_start_one() returns after the slot wait timeout' );
is_deeply( forks_names(), { long => 1 }, 'job is not started on slot wait timeout' );
clean();

##############################################################################
# forks_wait_count() and forks_wait_all() timeout
##############################################################################

clean();
forks_start_one( 'long',   4, sub { sleep 3; 0 } );
forks_start_one( 'short1', 4, sub { 0 } );
forks_start_one( 'short2', 4, sub { 0 } );
$t0 = time();
is( forks_wait_count( 1 ), 2, 'forks_wait_count( 1 ) returns the count of reaped forks' );
is( forks_count(), 1, 'forks_wait_count( 1 ) leaves one fork running' );
cmp_ok( time() - $t0, '<', 2, 'forks_wait_count( 1 ) returns without waiting for the long fork' );
is_deeply( forks_names(), { long => 1 }, 'forks_wait_count( 1 ) left the long fork running' );

$t0 = time();
forks_wait_all( 1 );
cmp_ok( time() - $t0, '<', 2.5, 'forks_wait_all( 1 ) returns after the timeout' );
is( forks_count(), 1, 'forks_wait_all( 1 ) leaves the long fork running' );
is( forks_wait_all(), 1, 'forks_wait_all() blocks until the long fork exits' );
clean();

##############################################################################
# forks_wait_few()
##############################################################################

clean();
forks_start_one( 'nap', 4, sub { sleep 1; 0 } );
is( forks_wait_few(), 0, 'forks_wait_few() does not wait for running forks' );
is( forks_count(), 1, 'forks_wait_few() leaves running forks' );
is( forks_wait_few( 0 ), 1, 'forks_wait_few( 0 ) blocks until a fork exits' );
is( forks_count(), 0, 'forks_wait_few( 0 ) reaped the fork' );

forks_start_one( 'quick', 4, sub { 0 } ) for 1 .. 3;
sleep 1;
is( forks_wait_few(), 3, 'forks_wait_few() reaps all already exited forks' );

##############################################################################
# unnamed forks and names counts
##############################################################################

clean();
forks_start_one( undef, 4, sub { sleep 1; 0 } );
forks_start_one( 'a',   4, sub { sleep 1; 0 } ) for 1 .. 2;
forks_start_one( 'b',   4, sub { sleep 1; 0 } );
is_deeply( forks_names(), { '*' => 1, a => 2, b => 1 }, 'forks_names() counts running forks per name, unnamed as "*"' );
forks_wait_all();
is( scalar( grep { $_->[3] eq '*' } @{ forks_exits() } ), 1, 'unnamed fork recorded as "*" in forks_exits()' );

##############################################################################
# exits list limit
##############################################################################

clean();
is( forks_set_exits_max(), undef, 'forks_set_exits_max() without argument returns undef (unlimited) by default' );
is( forks_set_exits_max( 2 ), 2, 'forks_set_exits_max( 2 ) returns the new limit' );
is( forks_set_exits_max(), 2, 'forks_set_exits_max() without argument returns the current limit' );
for my $i ( 1 .. 5 )
  {
  forks_start_one( "e$i", 4, sub { $i } );
  forks_wait_all();
  }
is( exits_str(), 'e4=4,e5=5', 'forks_set_exits_max( 2 ) keeps the last 2 exits' );

is( forks_set_exits_max( 1 ), 1, 'forks_set_exits_max( 1 )' );
is( exits_str(), 'e5=5', 'forks_set_exits_max() trims the list at once' );

is( forks_set_exits_max( 0 ), 0, 'forks_set_exits_max( 0 )' );
is_deeply( forks_exits(), [], 'forks_set_exits_max( 0 ) clears the list' );
forks_start_one( 'off', 4, sub { 0 } );
forks_wait_all();
is_deeply( forks_exits(), [], 'forks_set_exits_max( 0 ) disables recording' );

is( forks_set_exits_max( -1 ), undef, 'forks_set_exits_max() negative means unlimited' );
forks_start_one( "u$_", 4, sub { 0 } ) for 1 .. 3;
forks_wait_all();
is( scalar @{ forks_exits() }, 3, 'unlimited exits list records all' );

# the list belongs to the caller
my $exits = forks_exits();
@$exits = ();
is_deeply( forks_exits(), [], 'caller can clear the exits list through the reference' );

##############################################################################
# forks_reset_state(): clears forks and exits, keeps settings
##############################################################################

clean();
forks_set_exits_max( 5 );
forks_set_start_wait_to( 2 );
forks_start_one( 'r', 4, sub { 0 } );
forks_wait_all();
my $rpid = forks_start_one( 'r2', 4, sub { sleep 1; 0 } );
forks_reset_state();
is( forks_count(), 0, 'forks_reset_state() forgets tracked forks' );
is_deeply( forks_exits(), [], 'forks_reset_state() clears the exits list' );
is( forks_set_exits_max(), 5, 'forks_reset_state() keeps the exits limit' );
waitpid( $rpid, 0 ); # forgotten fork, reap it by hand

# forked child starts with reset state and the parent settings
clean();
forks_set_exits_max( 7 );
forks_start_one( 'before', 4, sub { 0 } );
forks_wait_all();
forks_start_one( 'busy', 4, sub { sleep 2; 0 } );
forks_start_one( 'inspect', 4, sub { file_save( "$TMP/child-state", join ',', forks_count(), scalar @{ forks_exits() }, forks_set_exits_max() ); 0 } );
forks_wait_all();
is( file_load( "$TMP/child-state" ), '0,0,7', 'child has no forks and no exits of the parent, keeps exits limit' );

##############################################################################
# signalling running forks
##############################################################################

clean();
forks_start_one( 'sleeper', 4, sub { $SIG{ 'TERM' } = sub { exit 0 }; sleep 30; return 0 } ) for 1 .. 2;
is( forks_count(), 2, 'two sleepers started' );
forks_stop_all();
is( forks_wait_all( 5 ), 2, 'forks_stop_all() terminated all forks' );
is( forks_count(), 0, 'no forks left after forks_stop_all()' );

clean();
forks_start_one( 'ignorer', 4, sub { $SIG{ 'TERM' } = 'IGNORE'; sleep 30; return 0 } );
forks_kill_all();
is( forks_wait_all( 5 ), 1, 'forks_kill_all() kills forks that ignore TERM' );
is( forks_exits()->[0][2], 9, 'forks_exits() records the KILL signal' );

is( forks_signal_all(), undef, 'forks_signal_all() without a signal returns undef' );

##############################################################################
# signal handler does not hang on a child ignoring TERM
##############################################################################

clean();
{
my $gfile = "$TMP/sig-grandchild";
my $ppid = fork();
die "fork: $!" unless defined $ppid;
if( $ppid == 0 )
  {
  # middle process: owns a child which ignores TERM
  forks_reset_state();
  forks_setup_signals( 1 );
  my $g = forks_start_one( 'stubborn', 4, sub { $SIG{ 'TERM' } = 'IGNORE'; $SIG{ 'INT' } = 'IGNORE'; sleep 60; return 0 } );
  file_save( $gfile, $g );
  sleep 60;
  POSIX::_exit( 0 );
  }
my $t = time() + 10;
select( undef, undef, undef, 0.1 ) while ! -s $gfile and time() < $t;
my $gpid = file_load( $gfile );
ok( $gpid > 0, 'signal handler test: stubborn child started' );
my $t0 = time();
kill( 'TERM', $ppid );
waitpid( $ppid, 0 );
my $took = time() - $t0;
is( $? >> 8, 111, 'signal handler exits with 111 when a child ignores TERM' );
cmp_ok( $took, '<=', 5, 'signal handler does not wait forever for a child ignoring TERM' );
ok( ! kill( 0, $gpid ), 'signal handler KILLs the child which ignored TERM' );
}

##############################################################################
# signal handlers
##############################################################################

my $old_int  = $SIG{ 'INT'  };
my $old_term = $SIG{ 'TERM' };
my $old_chld = $SIG{ 'CHLD' };
my $old_quit = $SIG{ 'QUIT' }; # QUIT must stay untouched (emergency stop)
forks_setup_signals();
is( ref( $SIG{ 'INT'  } ), 'CODE', 'forks_setup_signals() installs an INT handler' );
is( ref( $SIG{ 'TERM' } ), 'CODE', 'forks_setup_signals() installs a TERM handler' );
is( $SIG{ 'QUIT' }, $old_quit, 'forks_setup_signals() leaves QUIT untouched (emergency stop)' );
is( $SIG{ 'CHLD' } || 'DEFAULT', 'DEFAULT', 'forks_setup_signals() sets CHLD to DEFAULT' );
$SIG{ 'INT'  } = $old_int  || 'DEFAULT';
$SIG{ 'TERM' } = $old_term || 'DEFAULT';
$SIG{ 'CHLD' } = $old_chld || 'DEFAULT';
$SIG{ 'QUIT' } = $old_quit || 'DEFAULT';

##############################################################################

done_testing();
