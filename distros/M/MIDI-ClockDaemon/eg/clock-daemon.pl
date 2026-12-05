#!/usr/bin/env perl

use MIDI::ClockDaemon ();

my $bpm = shift || 60; # beats per minute

my $c = MIDI::ClockDaemon->new(
  bpm     => $bpm,
  verbose => 1,
);

$c->invoke_daemon;