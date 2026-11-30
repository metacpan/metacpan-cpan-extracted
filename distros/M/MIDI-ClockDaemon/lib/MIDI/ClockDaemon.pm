package MIDI::ClockDaemon;
our $AUTHORITY = 'cpan:GENE';

# ABSTRACT: Real-time MIDI clock client/server

our $VERSION = '0.0102';

use v5.40;
use strictures 2;
use Carp qw(croak);
use IO::Async::Loop;
use IO::Async::Timer::Periodic;
use IO::Async::Socket;
use IO::Socket::INET;
use MIDI::RtMidi::Util qw(out_port);
use Moo;
use Socket qw(pack_sockaddr_in inet_aton);
use namespace::clean;
# TODO use Types


has bpm => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a valid bpm" unless $_[0] =~ /^\d+$/ && $_[0] > 0 },
    default => 60,
);


has host => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a valid host name" unless $_[0] =~ /^[\d.]+$/ }, # TODO use IP type
    default => '127.0.0.1',
);


has loop => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a valid loop object" unless builtin::blessed($_[0]) && $_[0]->isa('IO::Async::Loop') },
    default => sub { IO::Async::Loop->new },
);


has midi_out => (
    is  => 'lazy',
    isa => sub { croak "$_[0] is not a valid midi_out object" unless builtin::blessed($_[0]) && $_[0]->isa('MIDI::RtMidi::FFI::Device::Out') },
);
sub _build_midi_out ($self) {
  my $midi_out = out_port($self->port_name);
  return $midi_out;
}


has port_num => (
    is  => 'lazy',
    isa => sub { croak "$_[0] is not a valid port number" unless $_[0] =~ /^\d+$/ && $_[0] > 0 },
);
sub _build_port_num ($self) {
  return $self->port_range->[0];
}


has port_name => (
    is  => 'ro',
    isa => sub { croak "$_[0] is not a valid port name" unless length $_[0] }, # XXX lame
);


has port_range => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a valid port range" unless ref $_[0] eq 'ARRAY' },
    default => sub { [9000 .. 9015] },
);


has send_clock => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a boolean" unless $_[0] =~ /^[01]$/ },
    default => 1,
);


has ppqn => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a whole number" unless $_[0] =~ /^\d+$/ && $_[0] > 0 },
    default => 24,
);


has tick_interval => (
    is => 'lazy',
);
sub _build_tick_interval {
  my ($self) = @_;
  return 60 / ($self->bpm * $self->ppqn);
}


has verbose => (
    is      => 'ro',
    isa     => sub { croak "$_[0] is not a boolean" unless $_[0] =~ /^[01]$/ },
    default => sub { 0 },
);


sub BUILD ($self, $args) {
  my $port = $self->port_num;
  croak "port_num $port is not in port_range"
    unless grep { $_ == $port } $self->port_range->@*;
}


sub invoke_daemon ($self) {
  my $socket = IO::Socket::INET->new(Proto => 'udp')
    or die "Cannot create UDP socket: $!\n";

  my @dests = map { pack_sockaddr_in($_, inet_aton($self->host)) } $self->port_range->@*;

  my $tick = 0;

  # graceful shutdown
  $self->loop->watch_signal(INT => sub {
      say "\nStopping MIDI clock";
      $self->loop->stop;
  });

  my $timer = IO::Async::Timer::Periodic->new(
    interval   => $self->tick_interval,
    reschedule => 'hard',
    on_tick    => sub {
      my $msg = pack('N', $tick);
      for my $dest (@dests) {
        $socket->send($msg, 0, $dest) // warn "send failed: $!\n";
      }
      $tick++;
    },
  );

  $self->loop->add($timer);
  $timer->start;

  say 'IO::Async Clock Daemon running at ',
    $self->bpm, ' BPM, sending to ', $self->host,
    ' ports ', $self->port_range->[0], '-', $self->port_range->[-1]
    if $self->verbose;

  $self->loop->run;
}


sub invoke_worker ($self, $cb) {
  croak 'port_name is required for a worker' unless defined $self->port_name;

  # graceful shutdown
  $self->loop->watch_signal(INT => sub {
      say "\nStopping worker for '", $self->port_name, "'...";
      $self->midi_out->panic;
      $self->loop->stop;
  });

  my $raw_sock = IO::Socket::INET->new(
      LocalAddr => $self->host,
      LocalPort => $self->port_num,
      Proto     => 'udp',
  ) or die "Can't bind UDP port ", $self->port_num, ": $!\n";

  my $async_sock = IO::Async::Socket->new(
      handle  => $raw_sock,
      on_recv => sub {
          my ($obj, $dgram, $addr) = @_;
          my $tick = unpack('N', $dgram);

          $self->midi_out->clock if $self->send_clock; # keep time!

          $cb->($self, $tick); # generic callback to do something cool
      },
  );

  $self->loop->add($async_sock);

  say 'Worker listening on UDP ', $self->port_num,
    " -> MIDI port matching '", $self->port_name, "'"
    if $self->verbose;

  $self->loop->run;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MIDI::ClockDaemon - Real-time MIDI clock client/server

=head1 VERSION

version 0.0102

=head1 SYNOPSIS

  # daemon:
  use MIDI::ClockDaemon ();
  my $bpm = shift || 60; # beats per minute
  my $c = MIDI::ClockDaemon->new(
    bpm     => $bpm,
    verbose => 1,
  );
  $c->invoke_daemon;

  # worker:
  use MIDI::ClockDaemon ();
  my $port_name = shift || die "Usage: $0 midi_port_substring [channel] [udp_port]\n";
  my $channel   = shift // 0;
  my $udp_port  = shift // 9000;
  my $c = MIDI::ClockDaemon->new(
      port_name => $port_name,
      port_num  => $udp_port,
      verbose   => 1,
  );
  my $cb = sub {
      my ($self, $tick) = @_;
      if ($tick % $self->ppqn == 0) {
          $self->midi_out->note_on($channel, 60, 100);
      }
      elsif ($tick % $self->ppqn == 12) {
          $self->midi_out->note_off($channel, 60, 0);
      }
  };
  $c->invoke_worker($cb);

=head1 DESCRIPTION

A C<MIDI::ClockDaemon> is a real-time MIDI clock client/server.

=head1 ATTRIBUTES

=head2 bpm

  $bpm = $c->bpm;

Beats per minute.

Default: C<60>

=head2 host

  $host = $c->host;

Where are we?

Default: C<127.0.0.1>

=head2 loop

  $loop = $c->loop;

An L<IO::Async::Loop> object.

=head2 midi_out

  $midi_out = $c->midi_out;

An L<MIDI::RtMidi::FFI::Device::Out> object.

=head2 port_num

  $port_num = $c->port_num;

Given worker port number.

Default: The first item in the B<port_range> list.

=head2 port_name

  $port_name = $c->port_name;

Full name or substring fragment of the MIDI output port.

Default: C<undef>

=head2 port_range

  $port_range = $c->port_range;

The range of 16 ports to use for broadcase/listening.

Default: C<9000 .. 9015>

=head2 send_clock

  $send_clock = $c->send_clock;

Send MIDI clock messages to the output port. When several workers share
one MIDI port, only one of them should do this. Otherwise the clock runs
too fast.

Default: C<1>

=head2 ppqn

  $ppqn = $c->ppqn;

Pulses per quarter-note.

Default: C<24>

=head2 tick_interval

  $tick_interval = $c->tick_interval;

Computation: C<60 / ($bpm * $ppqn)>

Which is approximately 0.020833s at 120 BPM.

=head2 verbose

  $verbose = $c->verbose;

Show progress.

=head1 METHODS

=head2 new

  $c = MIDI::ClockDaemon->new(verbose => 1);

Create a new C<MIDI::ClockDaemon> object.

=for Pod::Coverage BUILD

=head2 invoke_daemon

  $c->invoke_daemon;

Start the daemon!

=head2 invoke_worker

  $c->invoke_worker($cb);

Start a worker with a callback code reference.

=head1 SEE ALSO

L<Moo>

L<https://en.wikipedia.org/wiki/MIDI_beat_clock>

L<https://en.wikipedia.org/wiki/MIDI_timecode>

=cut

=head1 AUTHOR

Gene Boggs <gene.boggs@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Gene Boggs.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
