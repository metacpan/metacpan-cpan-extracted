#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Test::Exception;
use Data::Dumper::Compact qw(ddc);

use_ok 'MIDI::Util', qw(
    midi_dump
    reverse_dump
    midi_format
    set_chan_patch
    set_time_signature
    setup_score
    dura_size
    ticks
    timidity_conf
    get_microseconds
    score2events
    scale_names
    remove_notes
);

subtest exports => sub {
    my @exports = qw(
        midi_dump
        reverse_dump
        midi_format
        set_chan_patch
        set_time_signature
        setup_score
        dura_size
        ticks
        timidity_conf
        play_timidity
        play_fluidsynth
        get_microseconds
        score2events
        scale_names
        remove_notes
        TICKS
    );
    can_ok 'MIDI::Util', @exports;
    is_deeply [ sort @MIDI::Util::EXPORT_OK ], [ sort @exports ], 'EXPORT_OK';
    is_deeply \@MIDI::Util::EXPORT, [], 'nothing exported by default';
    is MIDI::Util::TICKS(), 96, 'TICKS';
};

my $score;
lives_ok {
    $score = setup_score()
} 'lives through setup_score';
isa_ok $score, 'MIDI::Simple', 'score';

subtest defaults => sub {
    is $score->Tempo, 96, 'Tempo';
    is $score->Volume, 120, 'Volume';
    is $score->Channel, 0, 'Channel';
    is $score->Octave, 4, 'Octave';

    is ticks($score), 96, 'ticks';

    is [$score->Score]->[1][0], 'time_signature', 'time signature added';
    is [$score->Score]->[1][2], 4, '4 beats';
};

subtest setting => sub {
    lives_ok {
        set_chan_patch( $score, 1, 1 )
    } 'lives through set_chan_patch';
    is $score->Channel, 1, 'Channel';
};

subtest set_time_signature => sub {
    my $s = MIDI::Simple->new_score;
    set_time_signature( $s, '6/8' );
    my ($event) = grep { $_->[0] eq 'time_signature' } $s->Score;
    is_deeply [ @$event[ 2 .. 5 ] ], [ 6, 3, 24, 8 ], '6/8';

    $s = MIDI::Simple->new_score;
    set_time_signature( $s, '3/4' );
    ($event) = grep { $_->[0] eq 'time_signature' } $s->Score;
    is_deeply [ @$event[ 2 .. 5 ] ], [ 3, 2, 18, 8 ], '3/4';
};

subtest dumping => sub {
    my $x = midi_dump('volume');
    is $x->{fff}, 127, 'volume';

    $x = midi_dump('length');
    is $x->{ddwn}, 7, 'length';

    $x = midi_dump('ticks');
    is $x->{ddwn}, 672, 'ticks';

    $x = midi_dump('note');
    is $x->{B}, 11, 'note';

    $x = midi_dump('note2number');
    is $x->{G10}, 127, 'note2number';

    $x = midi_dump('number2note');
    is $x->{127}, 'G10', 'number2note';

    $x = midi_dump('patch2number');
    is $x->{Gunshot}, 127, 'patch2number';

    $x = midi_dump('number2patch');
    is $x->{127}, 'Gunshot', 'number2patch';

    $x = midi_dump('notenum2percussion');
    is $x->{81}, 'Open Triangle', 'notenum2percussion';

    $x = midi_dump('percussion2notenum');
    is $x->{'Open Triangle'}, 81, 'percussion2notenum';

    $x = midi_dump('all_events');
    is $x->[-1], 'raw_data', 'all_events';

    $x = midi_dump('midi_events');
    is $x->[-1], 'set_sequence_number', 'midi_events';

    $x = midi_dump('meta_events');
    is $x->[-1], 'raw_data', 'meta_events';

    $x = midi_dump('text_events');
    is $x->[-1], 'text_event_0f', 'text_events';

    $x = midi_dump('nontext_meta_events');
    is $x->[-1], 'raw_data', 'nontext_meta_events';

    is_deeply midi_dump('bogus'), [], 'unknown name';
};

subtest reverse_dump => sub {
    my $x = reverse_dump('number2note');
    is $x->{G10}, 127, 'number2note';

    $x = reverse_dump('number2patch');
    is $x->{Gunshot}, 127, 'number2patch';

    $x = reverse_dump('percussion2notenum');
    is $x->{81}, 'Open Triangle', 'percussion2notenum';

    $x = reverse_dump('length', 2);
    is $x->{'7.00'}, 'ddwn', 'length with precision';
};

subtest midi_format => sub {
    my @notes = midi_format('C','C#','Db','D'); # C, Cs, Df, D
    is_deeply \@notes, [qw/C Cs Df D/], 'midi_format';
};

subtest dura_size => sub {
    is dura_size('qn'), 1, 'dura_size';
    is dura_size('wn'), 4, 'dura_size';
    is dura_size('d96'), 1, 'dura_size';
    is dura_size('d384'), 4, 'dura_size';
};

subtest timidity_conf => sub {
    my $sf = 'soundfont.sf2';
    like timidity_conf($sf), qr/$sf$/, 'timidity_conf';
    my $filename = 'timidity_conf';
    timidity_conf($sf, $filename);
    ok -e $filename, 'timidity_conf with filename';
    unlink $filename;
    ok !-e $filename, 'file unlinked';
};

subtest get_microseconds => sub {
    my $got = get_microseconds($score);
    is $got, 6250, 'get_microseconds';
};

subtest score2events => sub {
    my $got = score2events($score);
    is_deeply $got->[3], [ 'note_on', 0, 9, 42, 64 ], 'score2events';
};

subtest scale_names => sub {
    my $got = scale_names();
    is ref($got), 'ARRAY', 'scale_names';
    is @$got, 46, 'scale_names';
    is $got->[0], '3semitone', 'scale_names';
};

subtest remove_notes => sub {
    my $got = remove_notes([1], [qw(Gs5 C5 Ds5)]);
    is_deeply $got, ['Gs5','Ds5'], 'remove_notes';
    $got = remove_notes([1,2], [qw(Gs5 C5 Ds5)]);
    is_deeply $got, ['Gs5'], 'remove_notes';
    $got = remove_notes([], [qw(Gs5 C5 Ds5)]);
    is_deeply $got, [qw(Gs5 C5 Ds5)], 'remove_notes';
    $got = remove_notes([9], [qw(Gs5 C5 Ds5)]);
    is_deeply $got, [qw(Gs5 C5 Ds5)], 'remove_notes';
    $got = remove_notes([1,2], [qw(C D E F G A B)]);
    is_deeply $got, [qw(C F G A B)], 'remove_notes';
};

done_testing();