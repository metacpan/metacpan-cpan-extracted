#!/usr/bin/env perl

# Use a Markov network.

use strict;
use warnings;

use Data::Dumper::Compact 'ddc';
use MIDI::Util qw(setup_score midi_format);
use Music::Chord::Progression ();

my $score = setup_score();

my $prog = Music::Chord::Progression->new(
    markov => [
      [qw(0    0 0 0.1  0.65 0.25 0)], # 1
      [qw(0    0 0 0    0    0    0)], # 2
      [qw(0    0 0 0    0    0    0)], # 3
      [qw(0.65 0 0 0    0.25 0.1  0)], # 4
      [qw(0.1  0 0 0.25 0    0.65 0)], # 5
      [qw(0.25 0 0 0.65 0.1  0    0)], # 6
      [qw(0    0 0 0    0    0    0)], # 7
    ],
    verbose => 1,
);
my $chords = $prog->generate;

for my $chord (@$chords) {
    $score->n('wn', midi_format(@$chord));
}

$score->write_score("$0.mid");
