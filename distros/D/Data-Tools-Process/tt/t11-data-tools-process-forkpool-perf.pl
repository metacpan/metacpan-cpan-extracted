#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process::ForkPool latency and
#  performance
#  Copyright (c) 2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
# measures fork, round trip and wake-up latency, message
# throughput both ways, fairness under flood ($MSG_SINGLE_LOOP_MAX)
# and fpool_manage() wait, prints a results table at the end.
# sizes can be changed with environment variables:
#   FPOOL_PERF_WORKERS  (4)    forked processes
#   FPOOL_PERF_ROUNDS   (200)  round trips per worker
#   FPOOL_PERF_MESSAGES (5000) messages per worker in throughput tests
#   FPOOL_PERF_MSG_SIZE (100)  payload bytes per message
#   FPOOL_PERF_LOOP_SLEEP (0) main loop sleep when fpool_manage() returns 0
#   FPOOL_PERF_WAIT  (1)   fpool_manage() policy WAIT, seconds
#   FPOOL_PERF_MIN   (workers)    grow pool policy MIN, idle base is max( MIN, STEP )
#   FPOOL_PERF_MAX   (2 * MIN)    grow pool policy MAX
#   FPOOL_PERF_STEP  (MIN)        grow pool policy STEP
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
use Net::Tools::Socket::Err;
use Data::Tools::Process::ForkPool;

my $WORKERS     = $ENV{ 'FPOOL_PERF_WORKERS'  } || 4;
my $ROUNDS      = $ENV{ 'FPOOL_PERF_ROUNDS'   } || 200;
my $MESSAGES    = $ENV{ 'FPOOL_PERF_MESSAGES' } || 5000;
my $MSG_SIZE    = $ENV{ 'FPOOL_PERF_MSG_SIZE' } || 100;
my $WORKER_POLL = 0.0005; # worker sleep between fpool_recv_super() polls, it does not block

$SIG{ 'CHLD' } = 'DEFAULT'; # explicit default CHLD disposition in the supervisor

my $P = 'PERF';
my @RESULTS; # [ name, text ]

sub result
{
  push @RESULTS, [ @_ ];
}

# list of seconds to "n, min, avg, median, p95, max" in ms
sub lat_text
{
  my @s = sort { $a <=> $b } @_;
  return 'no samples' unless @s;
  my $avg = 0;
  $avg += $_ for @s;
  $avg /= @s;
  my $pc = sub { $s[ int( $_[ 0 ] * $#s + 0.5 ) ] };
  return sprintf( "n %5d  min %8.3f  avg %8.3f  med %8.3f  p95 %8.3f  max %8.3f ms",
                  scalar( @s ), map { $_ * 1000 } $s[ 0 ], $avg, $pc->( 0.5 ), $pc->( 0.95 ), $s[ -1 ] );
}

sub rate_text
{
  my $count = shift;
  my $bytes = shift;
  my $time  = shift || 0.000001;
  return sprintf( "%d msgs in %.3f s  %10.0f msgs/s  %8.2f MB/s", $count, $time, $count / $time, $bytes / $time / 1048576 );
}

# repeats a send while the peer queue is full (SOCK_E_AGAIN), returns its result
sub send_retry
{
  my $send = shift;
  while( 4 )
    {
    my $res = $send->();
    return $res unless defined $res and $res == 0 and $SOCK_ERR == SOCK_E_AGAIN;
    sleep( 0.0002 );
    }
}

sub worker
{
  $SIG{ 'TERM' } = 'DEFAULT';
  $SIG{ 'INT'  } = 'DEFAULT';

  my $count = 0; # payload messages from the supervisor
  srand( $$ ^ time() ); # forked processes inherit the parent's rand() state
  fpool_iam_idle();
  while( 4 )
    {
    my $msg = fpool_recv_super();
    if( ! defined $msg )
      {
      return 0 if $SOCK_ERR == SOCK_E_EOF; # supervisor gone
      sleep( $WORKER_POLL );
      next;
      }
    if( $msg eq 'PING' )
      {
      send_retry( sub { fpool_send_super( 'PONG' ) } );
      }
    elsif( $msg =~ /^STAMP (\S+)$/ )
      {
      # waits, then sends its own send time
      sleep( $1 );
      send_retry( sub { fpool_send_super( 'T ' . time() ) } );
      }
    elsif( $msg =~ /^TICKS (\d+) (\S+)$/ )
      {
      # sporadic traffic: $1 messages with own send time, random pause up to 2 * $2 before each
      for( 1 .. $1 )
        {
        sleep( rand( 2 * $2 ) );
        send_retry( sub { fpool_send_super( 'T ' . time() ) } );
        }
      send_retry( sub { fpool_send_super( 'DONE' ) } );
      }
    elsif( $msg =~ /^SPAM (\d+) (\d+)$/ )
      {
      my $data = 'x' x $2;
      send_retry( sub { fpool_send_super( $data ) } ) for 1 .. $1;
      send_retry( sub { fpool_send_super( 'DONE' ) } );
      }
    elsif( $msg eq 'COUNT' )
      {
      send_retry( sub { fpool_send_super( "COUNT $count" ) } );
      $count = 0;
      }
    elsif( $msg =~ /^HOLD (\S+)$/ )
      {
      # after a delay reports busy, then sends the time it went busy
      sleep( $1 );
      send_retry( sub { fpool_iam_busy() } );
      send_retry( sub { fpool_send_super( 'B ' . time() ) } );
      }
    elsif( $msg eq 'FREE' )
      {
      send_retry( sub { fpool_iam_idle() } );
      }
    elsif( $msg eq 'QUIT' )
      {
      return 0;
      }
    else
      {
      $count++;
      }
    }
}

# waits for the next message from $pid, returns it or undef on timeout
sub recv_wait
{
  my $pid = shift;
  my $to  = shift || 10;

  my $end = time() + $to;
  while( 4 )
    {
    my $msg = fpool_recv_from( $P, $pid );
    return $msg if defined $msg;
    my $left = $end - time();
    return undef if $left <= 0;
    fpool_update_state( $P, $left < 1 ? $left : 1 );
    }
}

# reads all messages of @pids until each sent DONE, returns count of others
sub drain_until_done
{
  my $to   = shift;
  my @pids = @_;

  my %done;
  my $count = 0;
  my $end = time() + $to;
  while( keys %done < @pids and time() < $end )
    {
    fpool_update_state( $P, 0.5 );
    for my $pid ( @pids )
      {
      while( defined( my $msg = fpool_recv_from( $P, $pid ) ) )
        {
        if( $msg eq 'DONE' ) { $done{ $pid }++ } else { $count++ }
        }
      }
    }
  return wantarray ? ( $count, scalar keys %done ) : $count;
}

##############################################################################
# fork and first state
##############################################################################

my $t0 = time();
my @pids = map { fpool_fork_one( $P, \&worker ) } 1 .. $WORKERS;
my $t1 = time();
is( scalar( grep { $_ > 0 } @pids ), $WORKERS, "forked $WORKERS processes" );

my $states = 0;
$states += fpool_update_state( $P, 1 ) while $states < $WORKERS and time() - $t1 < 10;
my $t2 = time();
is( $states, $WORKERS, 'all processes reported idle' );

result( "fork $WORKERS processes",             sprintf( "%.3f ms, %.3f ms per fork", ( $t1 - $t0 ) * 1000, ( $t1 - $t0 ) * 1000 / $WORKERS ) );
result( "fork to all idle states received",    sprintf( "%.3f ms", ( $t2 - $t0 ) * 1000 ) );

##############################################################################
# round trip latency, one worker at a time
##############################################################################

  {
  my @lat;
  my $lost = 0;
  for my $pid ( @pids )
    {
    for( 1 .. $ROUNDS )
      {
      my $st = time();
      fpool_send_to( $P, $pid, 'PING' );
      my $msg = recv_wait( $pid, 5 );
      if( defined $msg and $msg eq 'PONG' ) { push @lat, time() - $st } else { $lost++ }
      }
    }
  is( $lost, 0, 'round trip: every PING got PONG' );
  result( 'round trip, one worker at a time', lat_text( @lat ) );
  }

##############################################################################
# round trip latency, all workers at once
##############################################################################

  {
  my @lat;
  my $lost = 0;
  for( 1 .. $ROUNDS )
    {
    my $st = time();
    fpool_send_to( $P, $_, 'PING' ) for @pids;
    for my $pid ( @pids )
      {
      my $msg = recv_wait( $pid, 5 );
      $lost++ unless defined $msg and $msg eq 'PONG';
      }
    push @lat, time() - $st;
    }
  is( $lost, 0, 'round trip all: every PING got PONG' );
  result( "round trip, all $WORKERS workers at once", lat_text( @lat ) );
  }

##############################################################################
# fpool_update_state() wake-up latency: worker send time to supervisor wake
##############################################################################

  {
  my @lat;
  my $miss = 0;
  my $pid0 = $pids[ 0 ];
  for( 1 .. 50 )
    {
    fpool_send_to( $P, $pid0, 'STAMP 0.01' );
    my $mc  = fpool_update_state( $P, 5 );
    my $now = time();
    my $msg = fpool_recv_from( $P, $pid0 );
    if( $mc and defined $msg and $msg =~ /^T (\S+)$/ ) { push @lat, $now - $1 } else { $miss++ }
    }
  is( $miss, 0, 'wake-up: fpool_update_state() returned on every message' );
  result( 'fpool_update_state() wake-up after send', lat_text( @lat ) );
  }

##############################################################################
# throughput, workers to supervisor
##############################################################################

  {
  my $st = time();
  fpool_send_to( $P, $_, "SPAM $MESSAGES $MSG_SIZE" ) for @pids;
  my ( $count, $done ) = drain_until_done( 60, @pids );
  my $dt = time() - $st;
  is( $count, $MESSAGES * $WORKERS, 'throughput up: all messages received' );
  is( $done, $WORKERS, 'throughput up: all workers done' );
  result( "workers to supervisor, $MSG_SIZE bytes", rate_text( $count, $count * $MSG_SIZE, $dt ) );
  }

##############################################################################
# throughput, supervisor to workers
##############################################################################

  {
  my $data = 'y' x $MSG_SIZE;
  my $st = time();
  my $sent = 0;
  for( 1 .. $MESSAGES )
    {
    for my $pid ( @pids )
      {
      $sent++ if send_retry( sub { fpool_send_to( $P, $pid, $data ) } ) == 1;
      }
    }
  my $got = 0;
  for my $pid ( @pids )
    {
    fpool_send_to( $P, $pid, 'COUNT' );
    my $msg = recv_wait( $pid, 30 );
    $got += $1 if defined $msg and $msg =~ /^COUNT (\d+)$/;
    }
  my $dt = time() - $st;
  is( $sent, $MESSAGES * $WORKERS, 'throughput down: all messages sent' );
  is( $got,  $sent, 'throughput down: all messages received by workers' );
  result( "supervisor to workers, $MSG_SIZE bytes", rate_text( $got, $got * $MSG_SIZE, $dt ) );
  }

##############################################################################
# fairness: ping latency while another worker floods, by read limit (flood lasts longer than the pings)
##############################################################################

SKIP:
  {
  skip( 'fairness needs 2 or more workers', 4 ) if $WORKERS < 2;
  my ( $flood, $ping ) = @pids[ 0, 1 ];
  for my $limit ( $Data::Tools::Process::ForkPool::MSG_SINGLE_LOOP_MAX, 1_000_000 )
    {
    local $Data::Tools::Process::ForkPool::MSG_SINGLE_LOOP_MAX = $limit;
    fpool_send_to( $P, $flood, "SPAM " . ( $MESSAGES * 20 ) . " $MSG_SIZE" );
    sleep( 0.05 ); # let the flood start
    my @lat;
    my $lost = 0;
    for( 1 .. int( $ROUNDS / 4 ) + 1 )
      {
      my $st = time();
      fpool_send_to( $P, $ping, 'PING' );
      my $msg = recv_wait( $ping, 5 );
      if( defined $msg and $msg eq 'PONG' ) { push @lat, time() - $st } else { $lost++ }
      }
    my ( $count ) = drain_until_done( 60, $flood );
    is( $lost, 0, "fairness, read limit $limit: every PING got PONG" );
    is( $count, $MESSAGES * 20, "fairness, read limit $limit: all flood messages received" );
    result( "round trip during flood, read limit $limit", lat_text( @lat ) );
    }
  }

##############################################################################
# fpool_manage(): waits up to the policy wait, returns early on a message
##############################################################################

my $WAIT = $ENV{ 'FPOOL_PERF_WAIT' } // 1;
fpool_set_policy( $P, MIN => $WORKERS, MAX => $WORKERS, STEP => 1, WAIT => $WAIT );
  {
  my @idle;
  my @early;
  for( 1 .. 3 )
    {
    my $st = time();
    fpool_manage( $P, \&worker );
    push @idle, time() - $st;

    fpool_send_to( $P, $pids[ 0 ], 'STAMP 0.05' );
    $st = time();
    my $cc = fpool_manage( $P, \&worker );
    push @early, time() - $st;
    fpool_recv_from( $P, $pids[ 0 ] );
    }
  ok( ( grep { $_ >= $WAIT * 0.9 and $_ < $WAIT + 0.5 } @idle ) == 3, "fpool_manage() without messages waits about $WAIT s" );
  ok( ( grep { $_ < 0.5 } @early ) == 3, 'fpool_manage() returns soon after a message' ) if $WAIT > 0.5; # meaningless for short waits
  is( fpool_count( $P ), $WORKERS, 'fpool_manage() did not fork, pool is full' );
  result( "fpool_manage(), no messages, wait $WAIT s", lat_text( @idle ) );
  result( 'fpool_manage(), message after 50 ms',      lat_text( @early ) );
  }

##############################################################################
# supervisor main loop: fpool_manage(), drain messages, sleep 1 second when
# fpool_manage() returns 0 (no changes). measures loop count, supervisor CPU
# load and message latency (worker send time to supervisor fpool_recv_from())
##############################################################################

# main loop as a real supervisor runs it, idle phase then sporadic traffic
  {
  my $LOOP_SLEEP = $ENV{ 'FPOOL_PERF_LOOP_SLEEP' } // 0; # sleep when fpool_manage() returns 0
  my $TICKS      = 20;   # messages per worker
  my $TICK_PAUSE = 0.25; # average pause between them, seconds

  # one run of the main loop until $stop->() is true or $max seconds pass
  my $main_loop = sub
    {
    my $max  = shift;
    my $stop = shift;

    my %r = ( LOOPS => 0, ZERO => 0, LAT => [], MSGS => 0, DONE => 0 );
    my @c0 = times();
    my $w0 = time();
    while( time() - $w0 < $max and ! $stop->( \%r ) )
      {
      my $cc = fpool_manage( $P, \&worker );
      $r{ 'LOOPS' }++;
      for my $pid ( @pids )
        {
        while( defined( my $msg = fpool_recv_from( $P, $pid ) ) )
          {
          if( $msg =~ /^T (\S+)$/ ) { push @{ $r{ 'LAT' } }, time() - $1; $r{ 'MSGS' }++ }
          elsif( $msg eq 'DONE' )  { $r{ 'DONE' }++ }
          }
        }
      next if $cc;
      $r{ 'ZERO' }++;
      sleep( $LOOP_SLEEP ) if $LOOP_SLEEP > 0;
      }
    my @c1 = times();
    $r{ 'WALL' } = time() - $w0;
    $r{ 'CPU'  } = ( $c1[ 0 ] - $c0[ 0 ] ) + ( $c1[ 1 ] - $c0[ 1 ] );
    return \%r;
    };

  my $cpu_text = sub
    {
    my $r = shift;
    return sprintf( "%d loops (%d returned 0) in %.2f s, CPU %.3f s = %.1f%%",
                    $r->{ 'LOOPS' }, $r->{ 'ZERO' }, $r->{ 'WALL' }, $r->{ 'CPU' }, 100 * $r->{ 'CPU' } / ( $r->{ 'WALL' } || 1 ) );
    };

  # drop messages left by earlier sections (a no-wait fpool_manage() leaves
  # replies unread), so they are not counted as main loop traffic
  1 while fpool_update_state( $P, 0.2 ); # until 0.2 s pass with no message
  for my $pid ( @pids ) { 1 while defined fpool_recv_from( $P, $pid ) }

  # idle: no messages at all
  my $idle = $main_loop->( 3, sub { 0 } );
  result( "main loop idle 3 s, wait $WAIT s, sleep $LOOP_SLEEP s on 0", $cpu_text->( $idle ) );

  # sporadic traffic from all workers
  fpool_send_to( $P, $_, "TICKS $TICKS $TICK_PAUSE" ) for @pids;
  my $busy = $main_loop->( 60, sub { $_[ 0 ]{ 'DONE' } >= $WORKERS } );
  is( $busy->{ 'MSGS' }, $TICKS * $WORKERS, 'main loop: all sporadic messages received' );
  is( $busy->{ 'DONE' }, $WORKERS,          'main loop: all workers done' );
  result( "main loop traffic, wait $WAIT s, sleep $LOOP_SLEEP s on 0", $cpu_text->( $busy ) );
  result( "main loop traffic message latency",           lat_text( @{ $busy->{ 'LAT' } } ) );
  }

##############################################################################
# grow lag: all workers busy until fpool_manage() forks new ones, the same
# main loop (sleep $LOOP_SLEEP when fpool_manage() returns 0)
##############################################################################

# lag from the last worker going busy to the new forks, separate pool
  {
  my $LOOP_SLEEP = $ENV{ 'FPOOL_PERF_LOOP_SLEEP' } // 0;
  my $G          = 'GROW';
  my $GROUNDS    = 5;
  my $GMIN       = $ENV{ 'FPOOL_PERF_MIN'  } || $WORKERS;
  my $GMAX       = $ENV{ 'FPOOL_PERF_MAX'  } || 2 * $GMIN;
  my $GSTEP      = $ENV{ 'FPOOL_PERF_STEP' } || $GMIN;
  my $W          = $GMIN < $GSTEP ? $GSTEP : $GMIN; # first fill forks at least STEP, so idle base is max( MIN, STEP )

  # waits until the pool has $n processes and no messages come for 0.2 s,
  # without fpool_manage(), so nothing is forked
  my $settle = sub
    {
    my $n = shift;
    my $end = time() + 10;
    while( time() < $end )
      {
      fpool_wait_all( $G );
      last if fpool_count( $G ) == $n;
      sleep( 0.02 );
      }
    1 while fpool_update_state( $G, 0.2 );
    for my $pid ( fpool_pids( $G ) ) { 1 while defined fpool_recv_from( $G, $pid ) }
    return fpool_count( $G );
    };

  fpool_set_policy( $G, [ $W, $GMAX, $GSTEP, $WAIT ] );
  fpool_manage( $G, \&worker );
  is( $settle->( $W ), $W, "grow: pool has $W idle workers" );
  my @orig = fpool_pids( $G );

  my @lag;
  my @ready;
  my $fail = 0;
  for( 1 .. $GROUNDS )
    {
    fpool_send_to( $G, $_, 'HOLD ' . sprintf( '%.3f', rand( 0.5 ) ) ) for @orig;
    my $grown;
    my $w0 = time();
    while( time() - $w0 < 30 )
      {
      my $cc = fpool_manage( $G, \&worker );
      if( fpool_count( $G ) > $W ) { $grown = time(); last }
      sleep( $LOOP_SLEEP ) if ! $cc and $LOOP_SLEEP > 0;
      }
    # the time the last worker went busy, from its own message. the B message
    # comes right after the busy state, it may be still unread: read until
    # all are here
    my $last_busy;
    my %got_b;
    my $bend = time() + 5;
    while( 4 )
      {
      for my $pid ( @orig )
        {
        while( defined( my $msg = fpool_recv_from( $G, $pid ) ) )
          {
          next unless $msg =~ /^B (\S+)$/;
          $got_b{ $pid }++;
          $last_busy = $1 if $1 > $last_busy;
          }
        }
      last if keys %got_b == @orig or time() > $bend;
      fpool_update_state( $G, 0.1 );
      }
    if( $grown and $last_busy ) { push @lag, $grown - $last_busy } else { $fail++ }

    # new workers ready: their idle states read
    my %orig = map { $_ => 1 } @orig;
    my @new  = grep { ! $orig{ $_ } } fpool_pids( $G );
    # ready when every new pid has a state in fpool_stats(), the idle
    # states may be read already by the B message loop above
    my $new_re = join( '|', @new );
    my $ready_at;
    while( time() - $grown < 5 )
      {
      my $st = fpool_stats( $G );
      my $have = () = $st =~ /^  (?:$new_re) => - \[last state at (?!never)/mg;
      if( $have == @new ) { $ready_at = time(); last }
      fpool_update_state( $G, 0.1 );
      }
    push @ready, $ready_at - $last_busy if $ready_at and $last_busy;

    # back to $W idle workers
    fpool_send_to( $G, $_, 'QUIT' ) for @new;
    fpool_send_to( $G, $_, 'FREE' ) for @orig;
    $settle->( $W );
    }
  is( $fail, 0, 'grow: pool grew in every round' );
  result( "grow policy min $GMIN, max $GMAX, step $GSTEP, wait $WAIT s", '' );
  result( "grow lag, last busy to new forks, wait $WAIT s, sleep $LOOP_SLEEP s", lat_text( @lag ) );
  result( "grow lag, last busy to new workers idle",               lat_text( @ready ) );

  fpool_send_to( $G, $_, 'QUIT' ) for fpool_pids( $G );
  is( fpool_wait_all( $G, 10 ), $W, 'grow: all workers exited' );
  }

##############################################################################
# stop
##############################################################################

fpool_send_to( $P, $_, 'QUIT' ) for @pids;
is( fpool_wait_all( $P, 10 ), $WORKERS, 'all workers exited' );

##############################################################################
# results
##############################################################################

diag( '' );
diag( "ForkPool performance: $WORKERS workers, $ROUNDS rounds, $MESSAGES messages of $MSG_SIZE bytes, worker poll $WORKER_POLL s" );
diag( sprintf( "  %-44s %s", @$_ ) ) for @RESULTS;

done_testing();
