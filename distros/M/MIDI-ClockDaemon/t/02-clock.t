#!/usr/bin/env perl
# Yes, Claude generated these bits.
use v5.40;
use Test::More;
use IO::Async::Loop ();
use IO::Async::Timer::Countdown ();
use IO::Socket::INET ();
use Socket qw(pack_sockaddr_in inet_aton);
use lib 't/lib';
use Test::FakeMidiOut ();

use_ok 'MIDI::ClockDaemon';

# one UDP port per scenario, so a lingering socket never collides
my %port = (daemon => 9015, worker => 9010, quiet => 9011, signal => 9012);

for my $name (sort keys %port) {
    IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $port{$name},
        Proto     => 'udp',
    ) or plan skip_all => "Can't bind UDP port $port{$name}: $!";
}

# run $code once, $delay seconds after the loop starts
sub after ($loop, $delay, $code) {
    my $timer = IO::Async::Timer::Countdown->new(
        delay     => $delay,
        on_expire => $code,
    );
    $timer->start;
    $loop->add($timer);
    return $timer;
}

# Run a worker on $port with a fake MIDI port. $ticks are sent to it
# over UDP, then $stop->($loop) ends the run. Returns the worker, the
# fake port and the log of [ $self, $tick ] callback invocations.
sub run_worker ($port, $ticks, $stop, %args) {
    my $loop = IO::Async::Loop->new;
    my $fake = Test::FakeMidiOut->new;
    my $c    = MIDI::ClockDaemon->new(
        port_name => 'fake',
        port_num  => $port,
        loop      => $loop,
        midi_out  => $fake,
        %args,
    );

    my @log;
    my $sender = IO::Socket::INET->new(Proto => 'udp') or die "udp socket: $!\n";
    my $dest   = pack_sockaddr_in($port, inet_aton('127.0.0.1'));

    after($loop, 0.05, sub {
        $sender->send(pack('N', $_), 0, $dest) for @$ticks;
    });
    after($loop, 0.3, sub { $stop->($loop) });

    $c->invoke_worker(sub ($self, $tick) { push @log, [ $self, $tick ] });

    return ($c, $fake, \@log);
}

subtest 'daemon broadcasts consecutive ticks' => sub {
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $port{daemon},
        Proto     => 'udp',
    ) or die "listener: $!\n";
    $listener->blocking(0);

    my $loop = IO::Async::Loop->new;
    my $c    = MIDI::ClockDaemon->new(
        bpm        => 600, # a fast clock, so the run is short
        port_range => [ $port{daemon} ],
        loop       => $loop,
    );
    after($loop, 0.3, sub { $loop->stop });
    $c->invoke_daemon;

    my (@ticks, $buf);
    while (defined $listener->recv($buf, 4)) {
        push @ticks, unpack 'N', $buf;
    }

    cmp_ok scalar(@ticks), '>=', 3, 'received several ticks';
    is_deeply \@ticks, [ 0 .. $#ticks ], 'ticks are 0, 1, 2, ... with none missing';
};

subtest 'worker runs the callback and sends MIDI clock' => sub {
    my ($c, $fake, $log) = run_worker($port{worker}, [ 0 .. 4 ], sub ($loop) { $loop->stop });

    is_deeply [ map { $_->[1] } @$log ], [ 0 .. 4 ], 'callback saw every tick in order';
    is scalar(grep { $_->[0] == $c } @$log), 5, 'callback was given the worker';
    is $fake->count('clock'), 5, 'one MIDI clock per tick';
};

subtest 'send_clock => 0 sends no MIDI clock' => sub {
    my ($c, $fake, $log) = run_worker(
        $port{quiet}, [ 0 .. 2 ], sub ($loop) { $loop->stop }, send_clock => 0,
    );

    is scalar(@$log), 3, 'callback still runs';
    is $fake->count('clock'), 0, 'no MIDI clock';
};

subtest 'SIGINT panics the MIDI port and stops the worker' => sub {
    plan skip_all => 'no POSIX signals on this platform' if $^O eq 'MSWin32';

    my ($c, $fake, $log) = run_worker(
        $port{signal}, [ 0, 1 ], sub ($loop) { kill 'INT', $$ },
    );

    is scalar(@$log), 2, 'ticks arrived before the signal';
    is $fake->count('panic'), 1, 'panic sent exactly once';
};

done_testing;