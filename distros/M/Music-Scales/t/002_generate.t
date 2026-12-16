use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_notes);

my @cases = (
    [['C', 1],                  'C D E F G A B'],
    [['D', 1],                  'D E F# G A B C#'],
    [['Eb', 1],                 'Eb F G Ab Bb C D'],
    [['F#', 1],                 'F# G# A# B C# D# E#'],
    [['Gb', 1],                 'Gb Ab Bb Cb Db Eb F'],
    [['G#', 1],                 'G# A# B# C# D# E# F##'],
    [['Ab', 'minor'],           'Ab Bb Cb Db Eb Fb Gb'],
    [['c'],                     'C D E F G A B'],
    [['eb', 'dorian'],          'Eb F Gb Ab Bb C Db'],
    [['C', '1'],                'C D E F G A B'],
    [['C', 'bogus'],            'C D E F G A B'],
    [['C', undef],              'C D E F G A B'],
    [['G', 'hm'],               'G A Bb C D Eb F#'],
    [['G', 'mm'],               'G A Bb C D E F#'],
    [['G', 'mm', 1],            'G F Eb D C Bb A'],
    [['D', 'major', 1],         'D C# B A G F# E'],
    [['C', 'pmaj'],             'C D E G A'],
    [['A', 'pmin'],             'A C D E G'],
    [['C', 'wholetone'],        'C D E F# G# A#'],
    [['C', '3semitone'],        'C D# F# A'],
    [['C', '4semitone'],        'C E G#'],
    [['C', 'chromatic'],        'C C# D D# E F F# G G# A A# B'],
    [['C', 'chromatic', 1],     'C B Bb A Ab G Gb F E Eb D Db'],
    [['C', 'chromatic', 0, 'b'], 'C Db D Eb E F Gb G Ab A Bb B'],
    [['C', 'chromatic', 0, '#'], 'C C# D D# E F F# G G# A A# B'],
);

plan tests => scalar @cases;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', map { defined $_ ? $_ : 'undef' } @$args;
    is(join(' ', get_scale_notes(@$args)), $expected, $label);
}