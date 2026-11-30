#!/usr/bin/env perl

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
    if ($tick % $self->ppqn == 0) { # every ppqn quarter-note ticks
        $self->midi_out->note_on($channel, 60, 100);
    }
    elsif ($tick % $self->ppqn == $self->ppqn / 2) { # eighth-note
        $self->midi_out->note_off($channel, 60, 0);
    }
};

$c->invoke_worker($cb);