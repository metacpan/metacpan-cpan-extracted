use strict;
use warnings;

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Scalar::Util qw(refaddr);
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use lib 'lib';
use Developer::Dashboard::GoRoutine qw(go wait_all channel);

# R646 re-pin: this file's contract is the ruled named-channel
# surface - channel(send => 'name', value), my $v = channel(
# receive => 'name'), channel(slot => 'name', number) and
# channel(close => 'name'). The 0.12 object surface it used to pin
# (channel objects with capacity, size, send, receive and close
# methods, routine handles with status and kill) no longer exists
# in the contract: observations from inside a routine are recorded
# to files, completion is wait_all returning, and a waiter's
# release is close, exactly as in t/1016.

my $record_dir = tempdir( CLEANUP => 1 );

sub _record {
    my ( $name, $value ) = @_;
    my $path = "$record_dir/$name";
    open my $fh, '>', $path or die "record $path: $!";
    print {$fh} $value;
    close $fh;
}

sub _read_record {
    my ($name) = @_;
    my $path = "$record_dir/$name";
    return undef if !-e $path;
    open my $fh, '<', $path or die "read $path: $!";
    my $value = do { local $/; <$fh> };
    close $fh;
    return $value;
}

sub _spin {
    my ($seconds) = @_;
    my $end = time() + $seconds;
    while ( time() < $end ) { }
}

ok(
    ( grep { $_ eq 'channel' } @Developer::Dashboard::GoRoutine::EXPORT ) > 0,
    'channel is exported by the existing GoRoutine module',
);

# Rendezvous: with no slot call the channel has zero slots, so the
# send waits until a receiver takes the value.
go sub {
    my $value = channel( receive => 't244-rendezvous' );
    _record( 'rendezvous.txt', $value );
    exit;
};
channel( send => 't244-rendezvous', 'rendezvous' );
wait_all();
is( _read_record('rendezvous.txt'), 'rendezvous',
    'unbuffered send waits for a receiver' );

# Buffered FIFO: slot 2 queues two sends without a receiver; the
# receives take them in send order.
channel( slot => 't244-buffered', 2 );
channel( send => 't244-buffered', 'first' );
channel( send => 't244-buffered', 'second' );
is( channel( receive => 't244-buffered' ), 'first',
    'buffered receive preserves FIFO order (1)' );
is( channel( receive => 't244-buffered' ), 'second',
    'buffered receive preserves FIFO order (2)' );

# Close: receivers drain what is queued, then receive undef; a
# send after close dies loudly.
channel( slot => 't244-closing', 1 );
channel( send => 't244-closing', 'last' );
channel( close => 't244-closing' );
is( channel( receive => 't244-closing' ), 'last',
    'a closed channel drains its queued value' );
ok( !defined channel( receive => 't244-closing' ),
    'receive from a closed drained channel returns undef' );
my $send_error = eval { channel( send => 't244-closing', 'after-close' ); 1 } ? '' : $@;
like( $send_error, qr/closed/i, 'sending after close fails explicitly' );

# Values cross a channel by value, not by shared reference: the
# receiver gets an equal copy in its own interpreter, and changing
# the copy does not touch the sender's value. (The 0.12 engine
# passed the reference itself; the threaded engine cannot, and
# Michael's ruling is that nothing is shared user-side.)
channel( slot => 't244-ref', 1 );
my $sent = [ 1, 2, 3 ];
channel( send => 't244-ref', $sent );
my $got_ref = channel( receive => 't244-ref' );
is_deeply( $got_ref, [ 1, 2, 3 ], 'channel delivers an equal value' );
isnt( refaddr($got_ref), refaddr($sent),
    'the received reference is the receiver-side copy, not the sent reference' );
push @$got_ref, 4;
is_deeply( $sent, [ 1, 2, 3 ],
    'changing the received copy leaves the sender value untouched' );

# A routine blocked inside receive is released by closing the
# channel: it receives undef and finishes. (The 0.12 file also
# pinned cancelling a waiter through its routine handle; handles
# are abolished under W4, and cooperative cancellation is the
# context contract pinned in t/1016.)
go sub {
    my $value = channel( receive => 't244-waiting' );
    _record( 'woken.txt', defined $value ? $value : 'UNDEF' );
    exit;
};
go sub {
    _spin(0.4);
    channel( close => 't244-waiting' );
    exit;
};
wait_all();
is( _read_record('woken.txt'), 'UNDEF',
    'a waiter woken by close receives undef and finishes' );

# Two routines sending on the same rendezvous channel must both
# deliver: no value is lost or overwritten. (Q review 5953551354
# on PR #82.) Under genuine concurrency the ARRIVAL ORDER of two
# racing sends is the scheduler's, so this pins delivery of both
# values, not their order - send order within one sender is the
# C4 contract in t/1016.
go sub { channel( send => 't244-two', 'first' );  exit };
go sub { channel( send => 't244-two', 'second' ); exit };
go sub {
    my @got;
    push @got, channel( receive => 't244-two' ) for 1 .. 2;
    _record( 'two.txt', join( ',', sort @got ) );
    exit;
};
wait_all();
is( _read_record('two.txt'), 'first,second',
    'two concurrent unbuffered sends both arrive, none lost' );

# Carried from t/233 on its retirement (R646, ruled by Ryan): its
# two channel-adjacent blocks pinned a buffered channel's lifecycle
# and a reference crossing. The lifecycle observables already live
# above in named shape; the two that were not here are these - a
# receive on a channel closed while empty returns undef, and a
# hash reference crosses with its nested content intact while the
# sender's hash stays untouched by the receiver's changes.
channel( close => 't244-closedempty' );
ok( !defined channel( receive => 't244-closedempty' ),
    'a receive on a channel closed while empty returns undef' );
channel( slot => 't244-hashref', 1 );
my $sent_hash = { count => 1, nested => { word => 'kept' } };
channel( send => 't244-hashref', $sent_hash );
my $got_hash = channel( receive => 't244-hashref' );
is_deeply( $got_hash, { count => 1, nested => { word => 'kept' } },
    'a hash reference crosses with its nested content intact' );
$got_hash->{count} = 2;
is( $sent_hash->{count}, 1,
    'changing the received hash leaves the sender hash untouched' );

# Retired with the object surface, recorded so the loss is a
# decision and not an accident: the capacity and size accessors
# (the slot verb declares capacity now, and the contract has no
# size query), and routine-handle status reads (W4).

done_testing;

__END__

=head1 NAME

t/244-goroutine-channels.t - GoRoutine named channel contract tests

=head1 PURPOSE

Verifies the ruled GoRoutine channel API: rendezvous hand-over,
buffered FIFO transport under the slot verb, close behaviour
(drain, then undef; sends after close die), values crossing by
value rather than by shared reference, and waking a blocked
receiver by closing the channel.

=head1 WHY IT EXISTS

Channels are the contract's only user-side transport between
routines. This test prevents an integration that omits channels
or changes their Go-style blocking and close semantics, and it
records the two deliberate contract changes from the 0.12 object
surface: no channel objects, and no shared references.

=head1 WHEN TO USE

Run when changing the Dashboard GoRoutine XS, the channel
implementation, or module exports.

=head1 HOW TO USE

Build the XS bundle and run this test in the dev Docker service:

  d2 docker compose exec dev prove -Iblib/lib -Iblib/arch -Ilib -lv t/244-goroutine-channels.t

=head1 WHAT USES IT

Dashboard asynchronous code may use channels for communication
between GoRoutine workers. The test exercises only the public
Developer::Dashboard::GoRoutine API.

=head1 EXAMPLES

Run this contract alone:

  prove -Iblib/lib -Iblib/arch -Ilib -lv t/244-goroutine-channels.t

=cut
