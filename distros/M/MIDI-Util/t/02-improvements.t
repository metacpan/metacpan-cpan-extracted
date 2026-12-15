#!/usr/bin/env perl
use strict;
use warnings;

use File::Slurper qw(read_text);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Exception;
use Test::More;

use MIDI::Util qw(
    midi_dump
    reverse_dump
    midi_format
    set_time_signature
    setup_score
    dura_size
    get_microseconds
    remove_notes
    play_timidity
    play_fluidsynth
);

my $dir = tempdir( CLEANUP => 1 );

subtest midi_dump => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is_deeply midi_dump(undef), [], 'undef name';
    is_deeply midi_dump(), [], 'no name';
    is_deeply \@warnings, [], 'no warnings';

    my $x = midi_dump('volume');
    $x->{fff} = 0;
    is midi_dump('volume')->{fff}, 127, 'a copy is returned';
    is_deeply midi_dump('VOLUME'), midi_dump('volume'), 'case insensitive';
};

subtest reverse_dump => sub {
    is_deeply reverse_dump('bogus'), {}, 'unknown name';
    is_deeply reverse_dump('all_events'), {}, 'array dump';
    is reverse_dump('LENGTH', 2)->{'7.00'}, 'ddwn', 'case insensitive length';
};

subtest midi_format => sub {
    is_deeply [ midi_format(('A##', 'B##', 'E##', 'Gbb', 'Cbb')) ], [qw(B Cs Fs F Bf)], 'more accidentals';
    is_deeply [ midi_format(0, ('B##', 'Cbb')) ], ['C#', 'Bb'], 'without the flag';
    is_deeply [ midi_format(('B#4', 'Cb4', 'Cbb4', 'B##4', 'C#4')) ], [qw(C5 B3 Bf3 Cs5 Cs4)], 'octaves';
    is_deeply [ midi_format('r') ], ['r'], 'non-note passes through';
    is_deeply [ midi_format() ], [], 'empty list';
};

subtest set_time_signature => sub {
    my %expected = (
        '4/4'  => [ 4, 2, 18, 8 ],
        '2/2'  => [ 2, 1, 18, 8 ],
        '6/8'  => [ 6, 3, 24, 8 ],
        '7/16' => [ 7, 4, 24, 8 ],
    );
    for my $signature (sort keys %expected) {
        my $s = MIDI::Simple->new_score;
        set_time_signature($s, $signature);
        my ($event) = grep { $_->[0] eq 'time_signature' } $s->Score;
        is_deeply [ @$event[ 2 .. 5 ] ], $expected{$signature}, $signature;
    }

    for my $bad (qw(4 4/3 0/4 bogus)) {
        dies_ok {
            set_time_signature( MIDI::Simple->new_score, $bad )
        } "rejects $bad";
    }
};

subtest dura_size => sub {
    is dura_size('d48'), 0.5, 'half a beat';
    is dura_size('d144'), 1.5, 'beat and a half';
    is dura_size('d192', 192), 1, 'custom ppqn';
    is dura_size('bogus'), undef, 'unknown duration';
};

subtest setup_score => sub {
    throws_ok { setup_score( leadin => 2 ) } qr/Unknown arguments: leadin/, 'unknown argument';
    dies_ok { setup_score('lead_in') } 'odd number of arguments';
    lives_ok { setup_score( bpm => 120 ) } 'known argument';
};

subtest get_microseconds => sub {
    my $s = setup_score( bpm => 120 );
    is get_microseconds($s), 500_000 / 96, 'bpm of 120';

    @{ $s->{Score} } = grep { $_->[0] ne 'set_tempo' } @{ $s->{Score} };
    throws_ok { get_microseconds($s) } qr/no set_tempo/, 'no tempo event';
};

subtest remove_notes => sub {
    is_deeply remove_notes([1,1], [qw(C D E)]), [qw(C E)], 'duplicate indices';
    is_deeply remove_notes([2,0], [qw(C D E)]), ['D'], 'unordered indices';
    is_deeply remove_notes([0], []), [], 'no notes';

    my @notes = qw(C D E);
    remove_notes([1], \@notes);
    is_deeply \@notes, [qw(C D E)], 'input is not modified';
};

subtest _run => sub {
    throws_ok {
        MIDI::Util::_run('no-such-command-xyz')
    } qr/system\(no-such-command-xyz\) failed/, 'missing command';
};

subtest play_timidity => sub {
    no warnings qw(redefine once);
    my @cmd;
    local *MIDI::Util::_run = sub { @cmd = @_; return };

    my $score = setup_score( lead_in => 0 );

    my $midi = File::Spec->catfile($dir, 'plain.mid');
    play_timidity($score, $midi);
    is_deeply \@cmd, [ 'timidity', '-Od', $midi ], 'without a soundfont';
    ok -s $midi, 'midi file written';

    $midi = File::Spec->catfile($dir, 'font.mid');
    my $config = File::Spec->catfile($dir, 'timidity.cfg');
    play_timidity($score, $midi, 'font.sf2', $config);
    is_deeply \@cmd, [ 'timidity', '-c', $config, '-Od', $midi ], 'with a soundfont';
    is read_text($config), "soundfont font.sf2\n", 'config written';
};

subtest play_fluidsynth => sub {
    no warnings qw(redefine once);
    my @cmd;
    local *MIDI::Util::_run = sub { @cmd = @_; return };

    my $score = setup_score( lead_in => 0 );
    my $midi  = File::Spec->catfile($dir, 'fluid.mid');
    my $sf    = 'font.sf2';

    {
        local $^O = 'linux';
        play_fluidsynth($score, $midi, $sf);
        is_deeply \@cmd, [ 'fluidsynth', qw(-a alsa -m alsa_seq -i), $sf, $midi ], 'linux';
    }
    {
        local $^O = 'darwin';
        play_fluidsynth($score, $midi, $sf);
        is_deeply \@cmd, [ 'fluidsynth', qw(-a coreaudio -m coremidi -i), $sf, $midi ], 'darwin';
    }
    {
        local $^O = 'MSWin32';
        play_fluidsynth($score, $midi, $sf);
        is_deeply \@cmd, [ 'fluidsynth', $sf, $midi ], 'windows';
    }

    play_fluidsynth($score, $midi, $sf, [qw(-a pulseaudio)]);
    is_deeply \@cmd, [ 'fluidsynth', qw(-a pulseaudio), $sf, $midi ], 'custom config';

    play_fluidsynth($score, $midi, undef, []);
    is_deeply \@cmd, [ 'fluidsynth', $midi ], 'no soundfont';
};

done_testing();