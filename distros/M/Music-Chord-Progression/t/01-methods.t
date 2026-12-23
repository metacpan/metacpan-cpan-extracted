#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Test::Exception;

use_ok 'Music::Chord::Progression';

subtest defaults => sub {
    my $obj = new_ok 'Music::Chord::Progression';
    my $expect = ['C4','E4','G4'];
    my $got = $obj->generate;
    is scalar @$got, $obj->max, 'generate';
    is_deeply $got->[0], $expect, 'generate';
    is_deeply $got->[-1], $expect, 'generate';
    is_deeply $got, $obj->chords, 'generate';

    is @{ $obj->phrase }, $obj->max, 'phrase length';
    is @{ $obj->chords }, $obj->max, 'chords length';
};

subtest scale_note => sub {
    my $obj = new_ok 'Music::Chord::Progression' => [
        scale_note => 'Bb',
    ];
    my $expect = ['A#4','D5','F5'];
    my $got = $obj->generate;
    is_deeply $got->[0], $expect, 'generate';
    is_deeply $got->[-1], $expect, 'generate';

    $obj = new_ok 'Music::Chord::Progression' => [
        scale_note => 'A',
        scale_name => 'minor',
        chord_map  => ['m','dim','','m','m','',''],
    ];
    $expect = ['A4','C5','E5'];
    $got = $obj->generate;
    is_deeply $got->[0], $expect, 'generate';
    is_deeply $got->[-1], $expect, 'generate';
};

subtest flattening => sub {
    my $obj = new_ok 'Music::Chord::Progression' => [
        scale_note => 'Bb',
        flat       => 1,
    ];
    my $expect = ['Bb4','D5','F5'];
    my $got = $obj->generate;
    is_deeply $got->[0], $expect, 'flat';
    is_deeply $got->[-1], $expect, 'flat';
};

subtest substitution => sub {
    my $obj = new_ok 'Music::Chord::Progression' => [
        scale_note => 'Bb',
        flat       => 1,
    ];
    my $got = $obj->substitution('');
    ok $got eq 7 || $got eq 'M7', 'substitution';
    $got = $obj->substitution('m');
    ok $got eq 'm7' || $got eq 'mM7', 'substitution';
    $got = $obj->substitution(7);
    ok $got eq 9 || $got eq 11 || $got eq 13, 'substitution';

    # Always substitute
    $obj = new_ok 'Music::Chord::Progression' => [
        max        => 3,
        substitute => 1,
        sub_cond   => sub { 1 },
    ];
    $got = $obj->generate;
    ok @$_ > 3, 'sub_cond' for @$got;
};

subtest net => sub {
    my $obj = new_ok 'Music::Chord::Progression' => [
        max => 7,
        net => { 1 => [2], 2 => [3], 3 => [4], 4 => [5], 5 => [6], 6 => [7], 7 => [1] },
        resolve => 0,
        # verbose => 1,
    ];
    my $expect = [
        ['C4','E4','G4'], ['D4','F4','A4'], ['E4','G4','B4'],
        ['F4','A4','C5'], ['G4','B4','D5'], ['A4','C5','E5'],
        ['B4','D5','F5'],
    ];
    my $got = $obj->generate;
    is_deeply $got, $expect, 'generate';
};

subtest chord_map => sub {
    my $obj = new_ok 'Music::Chord::Progression' => [
        chord_map => [''],
    ];
    throws_ok { $obj->generate }
        qr/chord_map length must equal number of net keys/, 'invalid chord_map';

    $obj = new_ok 'Music::Chord::Progression' => [
        scale_name => 'chromatic',
    ];
    is_deeply $obj->chord_map, [('m') x 12], 'chromatic';
};

subtest markov => sub {
    my $cycle = [
        [qw(0 0.5 0 0 0 0 0)],
        [qw(0 0 0.5 0 0 0 0)],
        [qw(0 0 0 0.5 0 0 0)],
        [qw(0 0 0 0 0.5 0 0)],
        [qw(0 0 0 0 0 0.5 0)],
        [qw(0 0 0 0 0 0 0.5)],
        [qw(0.5 0 0 0 0 0 0)],
    ];
    my $obj = new_ok 'Music::Chord::Progression' => [
        max     => 7,
        markov  => $cycle,
        resolve => 0,
    ];
    my $expect = [
        ['C4','E4','G4'], ['D4','F4','A4'], ['E4','G4','B4'],
        ['F4','A4','C5'], ['G4','B4','D5'], ['A4','C5','E5'],
        ['B4','D5','F5'],
    ];
    is_deeply $obj->generate, $expect, 'generate';
    isa_ok $obj->graph, 'Graph::Weighted';
    ok $obj->graph->has_vertex(7), 'positions start at 1 and end at 7';
    ok !$obj->graph->has_vertex(0), 'there is no position 0';

    my $pair = [ map { [ (0) x 7 ] } 1 .. 7 ];
    $pair->[0][3] = 1;
    $pair->[3][0] = 1;

    $obj = new_ok 'Music::Chord::Progression' => [
        max    => 4,
        markov => $pair,
    ];
    $obj->generate;
    is_deeply $obj->phrase, [qw(C F C C)], 'markov is used instead of the default net';

    $obj = new_ok 'Music::Chord::Progression' => [
        max     => 4,
        markov  => $pair,
        tonic   => -1,
        resolve => -1,
    ];
    my @bad = grep { !/\A[CF]\z/ } map { $obj->generate; @{ $obj->phrase } } 1 .. 20;
    is_deeply \@bad, [], 'random start and end use markov positions';

    my $weighted = [ map { [ (0) x 7 ] } 1 .. 7 ];
    $weighted->[0][1] = 0.9;
    $weighted->[0][2] = 0.1;
    $obj = new_ok 'Music::Chord::Progression' => [
        max     => 2,
        markov  => $weighted,
        resolve => 0,
    ];
    srand 42;
    my $dm = grep { $obj->generate; $obj->phrase->[1] eq 'Dm' } 1 .. 1000;
    cmp_ok $dm, '>', 850, 'weighted choice favors the 0.9 transition';
    cmp_ok $dm, '<', 950, 'weighted choice still takes the 0.1 transition';

    throws_ok { Music::Chord::Progression->new(markov => {}) }
        qr/is not an arrayref/, 'markov must be an arrayref';
    throws_ok { Music::Chord::Progression->new(markov => [ 1, 2 ]) }
        qr/is not an arrayref/, 'markov rows must be arrayrefs';
    throws_ok { Music::Chord::Progression->new(markov => [ [ 1, 0 ], [ 0.5 ] ]) }
        qr/square matrix/, 'markov must be square';
    throws_ok { Music::Chord::Progression->new(markov => [ [ 1, -0.5 ], [ 0.5, 0.5 ] ]) }
        qr/-0.5 is not a valid probability/, 'negative probability';
    throws_ok { Music::Chord::Progression->new(markov => [ [ 1, 'x' ], [ 0.5, 0.5 ] ]) }
        qr/x is not a valid probability/, 'non-numeric probability';

    $obj = new_ok 'Music::Chord::Progression' => [
        markov => [ [ 1, 0 ], [ 0, 1 ] ],
    ];
    throws_ok { $obj->generate }
        qr/chord_map length must equal number of markov rows/, 'invalid chord_map';
};

done_testing();