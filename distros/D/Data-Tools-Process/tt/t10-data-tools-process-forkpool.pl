#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process::ForkPool
#  Copyright (c) 2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com>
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

use POSIX qw( WNOHANG );
use Time::HiRes qw( time sleep );
use Net::Tools::Socket::Pair;
use Net::Tools::Socket::Err; # $SOCK_ERR for fpool_recv_super()
use Data::Tools::Process::ForkPool;

ok( defined $Data::Tools::Process::ForkPool::VERSION, 'Data::Tools::Process::ForkPool loaded' );

my $MAIN_PID  = $$;
my $MAIN_PGRP = getpgrp( 0 );

# test worker: reports idle, then follows supervisor's commands
sub worker
{
  my $tag = shift;

  $SIG{ 'TERM' } = 'DEFAULT'; # do not inherit supervisor's handlers
  $SIG{ 'INT'  } = 'DEFAULT';

  fpool_iam_idle();
  while( 4 )
    {
    # fpool_recv_super() returns the message or undef, $SOCK_ERR tells why
    my $msg = fpool_recv_super();
    if( ! defined $msg )
      {
      return 0 if $SOCK_ERR == SOCK_E_EOF; # supervisor gone
      sleep( 0.02 ); # nothing yet
      next;
      }
    if(    $msg eq 'BUSY'  ) { fpool_iam_busy() }
    elsif( $msg eq 'IDLE'  ) { fpool_iam_idle() }
    elsif( $msg eq 'PING'  ) { fpool_send_super( "PONG $tag $$ " . getpgrp( 0 ) ) }
    elsif( $msg eq 'SPAM'  ) { fpool_send_super( "m$_" ) for 1 .. 5 }
    elsif( $msg eq 'ZERO'  ) { fpool_send_super( '0' ) } # false but defined message
    elsif( $msg eq '0'     ) { fpool_send_super( 'GOT0' ) } # "0" from the supervisor is a message
    elsif( $msg eq 'QUIT'  ) { return 7 }
    # closes its supervisor socket (and any other socket fd), keeps running
    elsif( $msg eq 'CLOSE' ) { for my $fd ( map { m{/(\d+)$} ? $1 : () } glob( '/proc/self/fd/*' ) ) { POSIX::close( $fd ) if ( readlink( "/proc/self/fd/$fd" ) // '' ) =~ /^socket:/ } sleep( 1.5 ); return 0 }
    elsif( $msg eq 'DIE'   ) { die "worker died (expected by the test)\n" }
    }
}

# polls $code until true or timeout
sub wait_until
{
  my $code = shift;
  my $to   = shift || 5;

  my $xt = time() + $to;
  while( time() < $xt )
    {
    return 1 if $code->();
    sleep( 0.05 );
    }
  return $code->() ? 1 : 0;
}

sub alive_count
{
  return scalar grep { kill( 0, $_ ) } @_;
}

# pids from fpool_stats() text
sub stats_pids
{
  my $pool = shift;
  return map { /^\s+(\d+) => [*-] / ? $1 : () }
         split /\n/, ( fpool_stats( $pool ) // '' );
}

sub recv_one
{
  my $pool = shift;
  my $pid  = shift;
  my $data = shift;
  # fpool_recv_from() returns the message, undef when none
  return wait_until( sub { fpool_update_state( $pool ); defined( $$data = fpool_recv_from( $pool, $pid ) ) } );
}

# stop all of pool and reap them
sub stop_pool
{
  my $pool = shift;
  fpool_stop_all( $pool );
  return wait_until( sub { fpool_wait_all( $pool ); ! fpool_count( $pool ) } );
}

##############################################################################
# arguments and unknown pools
##############################################################################

is( fpool_manage( 'T1', 'worker' ), undef, 'fpool_manage() with non-code sub returns undef' );
# fpool_manage() needs a policy, fpool_set_policy() creates the pool
is( fpool_manage( 'NOPOLICY', \&worker ), undef, 'fpool_manage() without a policy returns undef' );
is( fpool_count( 'NOPOLICY' ), undef, 'fpool_manage() without a policy does not create the pool' );
is( fpool_set_policy( 'NOPOLICY' ), 1, 'fpool_set_policy() with defaults returns 1' );
is( fpool_count( 'NOPOLICY' ), 0, 'fpool_set_policy() creates the pool' );
is( fpool_manage( 'NOPOLICY', \&worker ), 0, 'default policy (min 0, max 0) forks nothing, does not wait without processes' );
is( fpool_count( 'NOPOLICY' ), 0, 'default policy pool stays empty' );
is( fpool_discard( 'NOPOLICY', 1 ), 1, 'discarded' );
is( fpool_manage( 'NOPOLICY', \&worker ), undef, 'fpool_discard() removes the policy too' );
is( fpool_count( 'NOPE' ),         undef, 'fpool_count() of unknown pool is undef' );
is( fpool_busy_count( 'NOPE' ),    undef, 'fpool_busy_count() of unknown pool is undef' );
is( fpool_stats( 'NOPE' ),         undef, 'fpool_stats() of unknown pool is undef' );
is( fpool_wait_all( 'NOPE' ),      undef, 'fpool_wait_all() of unknown pool is undef' );
is( fpool_update_state( 'NOPE' ),  undef, 'fpool_update_state() of unknown pool is undef' );
is( fpool_send_to( 'NOPE', 1, 'x' ), undef, 'fpool_send_to() of unknown pool is undef' );
is( fpool_send_super( 'x' ),       undef, 'fpool_send_super() in the supervisor is undef' );
# fpool_pids() of unknown pool: empty list, undef in scalar context
is( scalar( my @np = fpool_pids( 'NOPE' ) ), 0, 'fpool_pids() of unknown pool returns empty list' );
is( scalar( fpool_pids( 'NOPE' ) ),      undef, 'fpool_pids() of unknown pool returns undef in scalar context' );

  {
  my $self_term = 0;
  local $SIG{ 'TERM' } = sub { $self_term++ };
  is( fpool_stop_all( 'NOPE' ), undef, 'fpool_stop_all() of unknown pool is undef' );
  sleep( 0.1 );
  is( $self_term, 0, 'fpool_stop_all() of unknown pool does not signal the supervisor' );
  }

# fpool_fork_one() creates an unknown pool, fpool_wait_one() returns the
# raw wait status as 4th value
  {
  my $sup_pid = $$;
  my $apid = fpool_fork_one( 'AUTO', sub { 3 } );
  ok( $apid > 0, 'fpool_fork_one() creates an unknown pool' );
  my @w;
  ok( wait_until( sub { @w = fpool_wait_one( 'AUTO' ); @w } ), 'fpool_wait_one() reaps the auto pool process' );
  is_deeply( \@w, [ $apid, 3, 0, 3 << 8 ], 'fpool_wait_one() returns ( pid, exit, signal, status )' );
  is( $$, $sup_pid, 'auto pool process never returns into the supervisor code' );
  }

##############################################################################
# filling up to min, process group
##############################################################################

my $P = 'test'; # lowercase, pool names are case insensitive

fpool_set_policy( $P, MIN => 3, MAX => 6, STEP => 2, WAIT => 0 ); # no wait, the checks below expect immediate returns
is( fpool_manage( $P, \&worker, 'A' ), 3, 'fpool_manage() starts min processes (min > step)' );
is( fpool_count( 'TEST' ), 3, 'fpool_count() sees min processes, name is case insensitive' );
my @pids = stats_pids( $P );
is( scalar @pids, 3, 'fpool_stats() lists all processes' );
# fpool_pids() lists the same pids as fpool_stats(), count in scalar context
is_deeply( [ sort { $a <=> $b } fpool_pids( 'TEST' ) ], [ sort { $a <=> $b } @pids ], 'fpool_pids() lists all processes, name is case insensitive' );
is( scalar( fpool_pids( $P ) ), fpool_count( $P ), 'fpool_pids() in scalar context is the process count' );
# fpool_pid() returns the fork time, undef for unknown pid or pool
ok( ( grep { abs( fpool_pid( $P, $_ ) - time() ) < 5 } @pids ) == 3, 'fpool_pid() returns the fork time of each process' );
is( fpool_pid( $P, 1 ),          undef, 'fpool_pid() of unknown pid is undef' );
is( fpool_pid( 'NOPE', $pids[ 0 ] ), undef, 'fpool_pid() of unknown pool is undef' );

# fpool_update_state() returns received messages count, wait for all 3 idle states
my $smc = 0;
ok( wait_until( sub { $smc += fpool_update_state( $P ); $smc >= 3 } ), 'fpool_update_state() reads idle states' );
is( $smc, 3, 'fpool_update_state() counts state messages' );
is( fpool_busy_count( $P ), 0, 'all processes are idle' );

my $msg;
my %pgrp;
for my $pid ( @pids )
  {
  fpool_send_to( $P, $pid, 'PING' );
  ok( recv_one( $P, $pid, \$msg ), "fpool_recv_from() gets reply from $pid" );
  my ( $tag, $rpid, $rpgrp ) = $msg =~ /^PONG (\S+) (\d+) (\d+)$/;
  is( $rpid, $pid, 'reply is from the right process' );
  is( $tag, 'A', 'extra fpool_manage() args are passed to the forked sub' );
  $pgrp{ $rpgrp }++;
  }
is( scalar keys %pgrp, 1, 'all pool processes are in one process group' );
my ( $pool_pgrp ) = keys %pgrp;
isnt( $pool_pgrp, $MAIN_PGRP, 'pool process group is not the supervisor one' );
is( $pool_pgrp, $pids[ 0 ], 'pool process group is the first forked pid' );

is( fpool_manage( $P, \&worker, 'A' ), 0, 'fpool_manage() does not grow when not all are busy, no changes' );

##############################################################################
# growing when all busy, max + step - 1 overflow
##############################################################################

# fpool_update_state() returns the messages count, check
# fpool_busy_count() after it; fpool_manage() returns all changes
# (exits + messages + new forks), all states are read before it
# polls states until the busy count is $n
sub busy_until
{
  my $pool = shift;
  my $n    = shift;
  return wait_until( sub { fpool_update_state( $pool ); fpool_busy_count( $pool ) == $n } );
}

fpool_send_to( $P, $_, 'BUSY' ) for stats_pids( $P );
ok( busy_until( $P, 3 ), 'all 3 busy' );

is( fpool_manage( $P, \&worker, 'A' ), 2, 'fpool_manage() grows by step when all are busy, only new forks changed' );
is( fpool_count( $P ), 5, 'fpool_count() after growing' );

# stats lines end with the last state time
my $stats = fpool_stats( $P );
like( $stats, qr/^POOL \[TEST\] busy \[3\] forks \[5\]$/m, 'fpool_stats() header' );
is( scalar( () = $stats =~ /^  \d+ => \* /mg ), 3, 'fpool_stats() lists 3 busy' );
is( scalar( () = $stats =~ /^  \d+ => - /mg ), 2, 'fpool_stats() lists 2 idle' );
# every process line has its last state time or "never"
is( scalar( () = $stats =~ /^  \d+ => [*-] \[last state at (?:never, never|\S.*\S, \d+ sec ago)\]$/mg ), 5, 'fpool_stats() lines show last state time or never' );
is( scalar( () = $stats =~ /^  \d+ => \* \[last state at \S.*\S, \d+ sec ago\]$/mg ), 3, 'fpool_stats() shows last state time' );

fpool_send_to( $P, $_, 'BUSY' ) for stats_pids( $P );
ok( busy_until( $P, 5 ), 'all 5 busy' );
is( fpool_manage( $P, \&worker, 'A' ), 2, 'fpool_manage() grows by step below max' );
is( fpool_count( $P ), 7, 'pool may overflow up to max + step - 1' );

fpool_send_to( $P, $_, 'BUSY' ) for stats_pids( $P );
ok( busy_until( $P, 7 ), 'all 7 busy' );
is( fpool_manage( $P, \&worker, 'A' ), 0, 'fpool_manage() does not grow at or above max, no changes' );

fpool_send_to( $P, $_, 'IDLE' ) for stats_pids( $P );
ok( busy_until( $P, 0 ), 'all idle again' );

# fpool_update_state() timeout: waits when nothing comes, returns at once on a message
  {
  my $ut = time();
  is( fpool_update_state( $P, 0.3 ), 0, 'fpool_update_state() with timeout and no messages returns 0' );
  my $ud = time() - $ut;
  ok( $ud >= 0.25 && $ud < 1, 'fpool_update_state() waits about the timeout' );
  fpool_send_to( $P, ( stats_pids( $P ) )[ 0 ], 'IDLE' );
  $ut = time();
  is( fpool_update_state( $P, 3 ), 1, 'fpool_update_state() with timeout reads the arriving message' );
  ok( time() - $ut < 2, 'fpool_update_state() with timeout returns soon after a message' );
  }

##############################################################################
# messages and queue limit
##############################################################################

# fpool_recv_from( $pool, $pid ) returns the message, undef when none
my $pid0 = ( stats_pids( $P ) )[ 0 ];
is( fpool_recv_from( $P, $pid0 ), undef, 'fpool_recv_from() with empty queue is undef' );
is( fpool_recv_from( $P, 1 ),     undef, 'fpool_recv_from() of unknown pid is undef' );
is( fpool_recv_from( 'NOPE', $pid0 ), undef, 'fpool_recv_from() of unknown pool is undef' );
is( fpool_send_to( $P, 1, 'PING' ),      undef, 'fpool_send_to() of unknown pid is undef' );

  {
  local $Data::Tools::Process::ForkPool::MSG_QUEUE_MAX = 3;
  fpool_send_to( $P, $pid0, 'SPAM' );
  fpool_send_to( $P, $pid0, 'BUSY' );
  # count messages: 5 spam + 1 state
  my $mc = 0;
  ok( wait_until( sub { $mc += fpool_update_state( $P ); fpool_busy_count( $P ) == 1 } ), 'state message after spam is applied' );
  is( $mc, 6, 'fpool_update_state() counts state and other messages' );
  my @got;
  push @got, $msg while defined( $msg = fpool_recv_from( $P, $pid0 ) );
  is_deeply( \@got, [ qw( m3 m4 m5 ) ], '$MSG_QUEUE_MAX keeps the newest messages' );
  fpool_send_to( $P, $pid0, 'IDLE' );
  ok( busy_until( $P, 0 ), 'idle again' );
  }

# $MSG_SINGLE_LOOP_MAX limits messages read from one process per call
  {
  local $Data::Tools::Process::ForkPool::MSG_SINGLE_LOOP_MAX = 2;
  fpool_send_to( $P, $pid0, 'SPAM' );
  sleep( 0.3 ); # all 5 are waiting
  is_deeply( [ map { fpool_update_state( $P ) } 1 .. 4 ], [ 2, 2, 1, 0 ], '$MSG_SINGLE_LOOP_MAX limits reads per call' );
  my @got;
  push @got, $msg while defined( $msg = fpool_recv_from( $P, $pid0 ) );
  is_deeply( \@got, [ qw( m1 m2 m3 m4 m5 ) ], 'limited reads keep all messages in order' );
  }

# "0" is a message, not the end of the queue
  {
  fpool_send_to( $P, $pid0, 'ZERO' );
  ok( recv_one( $P, $pid0, \$msg ), 'fpool_recv_from() returns "0" message as defined' );
  is( $msg, '0', 'fpool_recv_from() "0" message' );
  # "0" sent by the supervisor is received by fpool_recv_super() as a message
  fpool_send_to( $P, $pid0, '0' );
  ok( recv_one( $P, $pid0, \$msg ), 'fpool_recv_super() gets "0" message' );
  is( $msg, 'GOT0', 'fpool_recv_super() "0" message is defined' );
  }

  {
  fpool_send_to( $P, $pid0, 'SPAM' );
  my @got;
  wait_until( sub { fpool_update_state( $P ); push @got, $msg while defined( $msg = fpool_recv_from( $P, $pid0 ) ); @got >= 5 } );
  is_deeply( \@got, [ qw( m1 m2 m3 m4 m5 ) ], 'no queue limit by default' );
  }

##############################################################################
# stop all
##############################################################################

my @ppids = stats_pids( $P );
ok( fpool_stop_all( $P ) > 0, 'fpool_stop_all() signals the pool' );
ok( stop_pool( $P ), 'fpool_wait_all() reaps all stopped processes' );
is( fpool_count( $P ), 0, 'pool is empty' );
is( alive_count( @ppids ), 0, 'no stopped process is alive' );
is( scalar( my @ep = fpool_pids( $P ) ), 0, 'fpool_pids() of empty pool returns empty list' ); # fpool_pids() of emptied pool

  {
  my $self_term = 0;
  local $SIG{ 'TERM' } = sub { $self_term++ };
  is( fpool_stop_all( $P ), undef, 'fpool_stop_all() of empty pool is undef' );
  sleep( 0.1 );
  is( $self_term, 0, 'fpool_stop_all() of empty pool does not signal the supervisor' );
  }

##############################################################################
# exit codes, dying sub, busy count after reap
##############################################################################

my $X = 'EXITS';
fpool_set_policy( $X, [ 3, 3, 1, 0 ] );
is( fpool_manage( $X, \&worker, 'X' ), 3, 'started 3 processes' );
my ( $xq, $xd, $xk ) = stats_pids( $X );

fpool_send_to( $X, $xq, 'BUSY' );
ok( wait_until( sub { fpool_update_state( $X ); fpool_busy_count( $X ) == 1 } ), 'one busy' );

my $main_pid = $$;
fpool_send_to( $X, $xq, 'QUIT' );
fpool_send_to( $X, $xd, 'DIE'  );
kill( 'KILL', $xk );

my %exits;
ok( wait_until( sub {
                    while( 4 )
                      {
                      my ( $pid, $exit, $xsig ) = fpool_wait_one( $X );
                      last unless $pid;
                      $exits{ $pid } = [ $exit, $xsig ];
                      }
                    ! fpool_count( $X );
                    } ),
    'fpool_wait_one() reaps all 3' );

is( scalar( my @r = fpool_wait_one( $X ) ),      0, 'fpool_wait_one() of empty pool returns empty list' );
is( scalar( my @u = fpool_wait_one( 'NOPE' ) ),  0, 'fpool_wait_one() of unknown pool returns empty list' );
is( scalar( fpool_wait_one( $X ) ),          undef, 'fpool_wait_one() of empty pool returns undef in scalar context' );
is( $$, $main_pid, 'forked processes never return into the supervisor code' );
is_deeply( $exits{ $xq }, [ 7,   0 ], 'fpool_wait_one() returns sub return value as exit code' );
is_deeply( $exits{ $xd }, [ 255, 0 ], 'fpool_wait_one() returns 255 when sub dies' );
is_deeply( $exits{ $xk }, [ 0,   9 ], 'fpool_wait_one() returns the exit signal' );
is( fpool_busy_count( $X ), 0, 'busy count drops when a busy process is reaped' );
# reaped pid is no longer in the pool, its fpool_recv_from() undef is not an empty queue
is( fpool_pid( $X, $xq ),        undef, 'fpool_pid() of reaped process is undef' );
is( fpool_recv_from( $X, $xq ),  undef, 'fpool_recv_from() of reaped process is undef' );
like( fpool_stats( $X ), qr/^POOL \[EXITS\] busy \[0\] forks \[0\]$/m, 'fpool_stats() of empty pool' );

##############################################################################
# min 0, fpool_fork_one()
##############################################################################

my $Z = 'ZERO';
fpool_set_policy( $Z, MAX => 4, STEP => 2, WAIT => 0 ); # MIN default 0
is( fpool_manage( $Z, \&worker, 'Z' ), 2, 'min 0: empty pool counts as all busy, step processes started' );
is( fpool_fork_one( $Z, 'worker' ), undef, 'fpool_fork_one() with non-code sub returns undef' );
my $fpid = fpool_fork_one( $Z, \&worker, 'F' );
ok( $fpid > 0, 'fpool_fork_one() starts a process in existing pool' );
is( fpool_count( $Z ), 3, 'fpool_fork_one() process is counted' );
ok( ( grep { $_ == $fpid } fpool_pids( $Z ) ), 'fpool_pids() lists the fpool_fork_one() pid' ); # fpool_pids() sees forked pid
fpool_send_to( $Z, $fpid, 'PING' );
ok( recv_one( $Z, $fpid, \$msg ), 'fpool_fork_one() process replies' );
like( $msg, qr/^PONG F $fpid \d+$/, 'fpool_fork_one() passes extra args' );
ok( stop_pool( $Z ), 'stopped' );

# fpool_manage() waits up to the policy $wait in poll(), a message
# or an exit (EOF on its socket) ends the wait, the exited process
# is reaped and replaced in the same call
##############################################################################
# fpool_manage() wait from the policy
##############################################################################

{
my $W = 'WAIT';
is( fpool_set_policy( $W, [ 1, 1, 1, 0.5 ] ), 1, 'policy with 0.5 s wait' );
is( fpool_manage( $W, \&worker, 'W' ), 1, 'fpool_manage() forks min, no wait without processes' );
my ( $wpid ) = fpool_pids( $W );
1 while fpool_manage( $W, \&worker, 'W' ) > 0; # read the start idle state

my $t0 = time();
is( fpool_manage( $W, \&worker, 'W' ), 0, 'fpool_manage() without messages, no changes' );
my $dt = time() - $t0;
ok( $dt >= 0.45 && $dt < 1, "fpool_manage() waited the policy wait ($dt s)" );

fpool_send_to( $W, $wpid, 'PING' );
$t0 = time();
is( fpool_manage( $W, \&worker, 'W' ), 1, 'fpool_manage() reads the reply, one change' );
$dt = time() - $t0;
ok( $dt < 0.3, "a message ends the wait at once ($dt s)" );
like( fpool_recv_from( $W, $wpid ), qr/^PONG W $wpid /, 'reply queued' );

fpool_send_to( $W, $wpid, 'QUIT' );
$t0 = time();
my $cc = 0;
# EOF may come a moment before the process is reapable, allow a second call
for( 1 .. 2 ) { $cc += fpool_manage( $W, \&worker, 'W' ); last if ! fpool_pid( $W, $wpid ) }
$dt = time() - $t0;
is( fpool_pid( $W, $wpid ), undef, 'exited process reaped' );
is( $cc, 2, 'one exit and one new fork' );
is( fpool_count( $W ), 1, 'exited process replaced' );
ok( $dt < 1.5, "an exit ends the wait, reap checked once per second ($dt s)" ); # no socket left: wait_all() first exit, 1 s steps

is( fpool_set_policy( $W, MIN => 2, MAX => 2, STEP => 1, WAIT => -5 ), 1, 'policy changed, negative wait' );
$t0 = time();
fpool_manage( $W, \&worker, 'W' ) for 1 .. 2;
is( fpool_count( $W ), 2, 'fpool_manage() follows the changed policy' );
1 while fpool_manage( $W, \&worker, 'W' ) > 0;
$t0 = time();
fpool_manage( $W, \&worker, 'W' );
$dt = time() - $t0;
ok( $dt >= 0.9 && $dt < 1.5, "negative wait is 1 second ($dt s)" );
ok( stop_pool( $W ), 'stopped' );
}

# a process which closes its socket and keeps running: counted busy,
# no socket left to poll, so fpool_manage() waits up to WAIT for its exit
##############################################################################
# closed socket, empty poll set
##############################################################################

{
my $E = 'EOFS';
fpool_set_policy( $E, [ 1, 1, 1, 5 ] ); # 5 s WAIT
is( fpool_manage( $E, \&worker, 'E' ), 1, 'eof: one process started' );
my ( $epid ) = fpool_pids( $E );
ok( wait_until( sub { fpool_update_state( $E ); fpool_stats( $E ) =~ /^  $epid => - \[last state at (?!never)/m } ), 'eof: idle state read' );
is( fpool_busy_count( $E ), 0, 'eof: idle' );

fpool_send_to( $E, $epid, 'CLOSE' );
my $t0 = time();
fpool_manage( $E, \&worker, 'E' ); # woken by EOF
my $dt = time() - $t0;
ok( $dt < 1, "eof: EOF ends the 5 s wait ($dt s)" );
is( fpool_busy_count( $E ), 1, 'eof: process which closed its socket is counted busy' );
is( fpool_pid( $E, $epid ) > 0, 1, 'eof: still in the pool, not reaped' );

# no socket left: waits for the exit (1.5 s after CLOSE), not the full 5 s WAIT
$t0 = time();
fpool_manage( $E, \&worker, 'E' );
$dt = time() - $t0;
ok( $dt < 3.5, "eof: empty poll set waits for the first exit, not the full wait ($dt s)" );
is( fpool_pid( $E, $epid ), undef, 'eof: reaped in the same call' );
is( fpool_count( $E ), 1, 'eof: replaced in the same call' );
ok( stop_pool( $E ), 'stopped' );

# no processes at all (MAX 0): nothing to poll or reap, does not wait
fpool_set_policy( $E, [ 0, 0, 1, 5 ] );
$t0 = time();
fpool_manage( $E, \&worker, 'E' );
$dt = time() - $t0;
ok( $dt < 0.1, "empty pool: does not wait ($dt s)" );
is( fpool_count( $E ), 0, 'empty pool: nothing forked with MAX 0' );
}

##############################################################################
# foreign children are not reaped by the pool
##############################################################################

my $R = 'FOREIGN';
fpool_set_policy( $R, [ 1, 1, 1, 0 ] );
fpool_manage( $R, \&worker, 'R' );

my $plain = fork();
die "fork: $!\n" unless defined $plain;
POSIX::_exit( 5 ) unless $plain;

sleep( 0.5 );
fpool_wait_all( $R ) for 1 .. 3;
is( fpool_count( $R ), 1, 'pool process still counted' );
is( waitpid( $plain, WNOHANG ), $plain, 'pool did not reap a foreign child' );
is( $? >> 8, 5, 'foreign child exit code is intact' );
ok( stop_pool( $R ), 'stopped' );

##############################################################################
# fpool_wait_all() with timeout
##############################################################################

my $W = 'WAITALL';
my @wpids = map { fpool_fork_one( $W, \&worker, 'W' ) } 1 .. 2;
is( fpool_count( $W ), 2, 'started 2 processes' );
fpool_send_to( $W, $_, 'QUIT' ) for @wpids;
sleep( 0.5 );

my $wt = time();
is( fpool_wait_all( $W, 5 ), 2, 'fpool_wait_all() with timeout counts reaped processes' );
ok( time() - $wt < 2, 'fpool_wait_all() with timeout returns when pool is empty' );
is( fpool_count( $W ), 0, 'fpool_wait_all() with timeout reaped all' );

fpool_fork_one( $W, \&worker, 'W' );
$wt = time();
is( fpool_wait_all( $W, 1 ), undef, 'fpool_wait_all() timeout with running process reaps none' );
my $wd = time() - $wt;
ok( $wd >= 0.9 && $wd < 2.5, 'fpool_wait_all() waits about the timeout' );
is( fpool_count( $W ), 1, 'running process still counted' );
ok( stop_pool( $W ), 'stopped' );

my $wpid = fpool_fork_one( $W, sub { sleep( 1.5 ); 0 } );
ok( $wpid > 0, 'started late-exiting process' );
$wt = time();
is( fpool_wait_all( $W, 5 ), 1, 'fpool_wait_all() with timeout reaps process exiting during the wait' );
ok( time() - $wt < 4, 'fpool_wait_all() returns soon after the last exit' );

# fpool_pids() keeps an exited process until it is reaped
my $epid = fpool_fork_one( $W, sub { 0 } );
sleep( 0.5 );
is_deeply( [ fpool_pids( $W ) ], [ $epid ], 'fpool_pids() lists exited process until reaped' );
ok( fpool_pid( $W, $epid ), 'fpool_pid() finds exited process until reaped' );
$wt = time(); # negative timeout returns at once when something is already exited
is( fpool_wait_all( $W, -5 ), 1, 'fpool_wait_all() with negative timeout reaps already exited' );
ok( time() - $wt < 0.5, 'fpool_wait_all() with negative timeout returns at once after a reap' );
is( scalar( my @rp = fpool_pids( $W ) ), 0, 'fpool_pids() drops the reaped process' );
is( fpool_pid( $W, $epid ), undef, 'fpool_pid() drops the reaped process' );

# negative timeout: waits for the first exit only, the rest keep running
my $lpid = fpool_fork_one( $W, \&worker, 'W' );
my $spid = fpool_fork_one( $W, sub { sleep( 1.5 ); 0 } );
$wt = time();
is( fpool_wait_all( $W, -5 ), 1, 'fpool_wait_all() with negative timeout waits for the first exit' );
$wd = time() - $wt;
ok( $wd >= 1.4 && $wd < 3.5, "fpool_wait_all() with negative timeout returns after the first exit ($wd s)" );
is( fpool_pid( $W, $spid ), undef, 'fpool_wait_all() with negative timeout reaped the exited process' );
ok( fpool_pid( $W, $lpid ), 'fpool_wait_all() with negative timeout left the running process' );

# negative timeout without any exit waits about abs( timeout )
$wt = time();
is( fpool_wait_all( $W, -1 ), undef, 'fpool_wait_all() with negative timeout and no exit reaps none' );
$wd = time() - $wt;
ok( $wd >= 0.9 && $wd < 2.5, "fpool_wait_all() with negative timeout waits about abs( timeout ) ($wd s)" );
ok( stop_pool( $W ), 'stopped' );

##############################################################################
# fpool_discard()
##############################################################################

is( fpool_discard( 'NOPE' ), undef, 'fpool_discard() of unknown pool is undef' );

my $D = 'DISCARD';
my $dpid = fpool_fork_one( $D, sub { sleep( 1.5 ); 0 } );
ok( $dpid > 0, 'started process to discard' );
is( fpool_discard( $D ), 1, 'fpool_discard() waits and reaps, returns 1' );
is( fpool_count( $D ), undef, 'discarded pool is gone' );
is( waitpid( $dpid, WNOHANG ), -1, 'fpool_discard() reaped the process' );

my $ipid = fpool_fork_one( $D, sub { sleep( 30 ); 0 } );
ok( $ipid > 0, 'started process to discard immediately' );
my $it = time();
is( fpool_discard( $D, 1 ), 1, 'fpool_discard() immediate returns 1' );
ok( time() - $it < 1, 'fpool_discard() immediate does not wait' );
is( fpool_count( $D ), undef, 'immediately discarded pool is gone' );
kill( 'KILL', $ipid );
is( waitpid( $ipid, 0 ), $ipid, 'immediately discarded process is left to the caller to reap' );

# fpool_recv_super() returns undef with SOCK_E_EOF when the supervisor closes
  {
  my $epid = fpool_fork_one( 'EOF', sub {
                             while( 1 )
                               {
                               my $m = fpool_recv_super();
                               return 9 if ! defined $m and $SOCK_ERR == SOCK_E_EOF;
                               sleep( 0.02 );
                               }
                             } );
  sleep( 0.2 );
  fpool_discard( 'EOF', 1 ); # closes the supervisor side socket
  ok( wait_until( sub { waitpid( $epid, WNOHANG ) == $epid } ), 'forked process exits when the supervisor socket closes' );
  is( $? >> 8, 9, 'fpool_recv_super() sees SOCK_E_EOF' );
  }

##############################################################################

done_testing();
