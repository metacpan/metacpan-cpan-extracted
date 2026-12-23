#!/usr/bin/env perl

# generate chords over a chromatic network

use strict;
use warnings;

use Data::Dumper::Compact 'ddc';
use MIDI::Util qw(setup_score midi_format);
use Music::Chord::Progression ();

my $score = setup_score();

my $n = 12; # Number of chromatic scale notes

# every vertex points to every vertex, including itself
my $net = { map { $_ => [1 .. $n] } 1 .. $n };
# every vertex has equal probability = 1
my $markov = [ map { [ (1) x $n ] } 1 .. $n ];

# Set all chords to minor
my $chord_map = [ ('m') x $n ];

my $prog = Music::Chord::Progression->new(
    # net        => $net,
    markov     => $markov,
    chord_map  => $chord_map,
    scale_name => 'chromatic',
    substitute => 1,  # do substitute for extended chords
    tonic      => -1, # random starting chord
    resolve    => -1, # end with a random chord
    verbose    => 1,
);
my $chords = $prog->generate;

for my $chord (@$chords) {
    $score->n('wn', midi_format(@$chord));
}

$score->write_score("$0.mid");
