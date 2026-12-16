use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_notes get_scale_nums);

my @cases = (
    [['C',  'blues'],      'C Eb F Gb G Bb'],
    [['A',  'blues'],      'A C D Eb E G'],
    [['G',  'blues'],      'G Bb C Db D F'],
    [['F#', 'blues'],      'F# A B C C# E'],
    [['C#', 'blues'],      'C# E F# G G# B'],
    [['Eb', 'blues'],      'Eb Gb Ab A Bb Db'],
    [['C',  'blues', 1],   'C Bb G Gb F Eb'],
    [['C',  'blues', 0, '#'], 'C D# F F# G A#'],
    [['C',  'wholetone'],  'C D E F# G# A#'],
    [['Db', 'wholetone'],  'Db Eb F G A B'],
    [['Eb', 'wholetone'],  'Eb F G A B Db'],
    [['G',  'wholetone'],  'G A B C# D# F'],
    [['C',  'wholetone', 1], 'C A# G# F# E D'],
    [['C',  'augmented'],  'C D# E G Ab B'],
    [['Eb', 'augmented'],  'Eb Gb G Bb B D'],
    [['D#', 'augmented'],  'D# F# G A# B D'],
    [['A#', 'augmented'],  'A# C# D F F# A'],
    [['C',  'augmented', 1], 'C B Ab G E D#'],
    [[3,    'blues'],      'C Eb F Gb G Bb'],
);

my %base = (A => 0, B => 2, C => 3, D => 5, E => 7, F => 8, G => 10);

sub pitch_class {
    my ($note) = @_;
    my ($letter, $acc) = $note =~ /^([A-G])(#*|b*)$/ or return;
    my $offset = ($acc =~ tr/#//) - ($acc =~ tr/b//);
    return ($base{$letter} + $offset) % 12;
}

my @keys = map { my $l = $_; map { "$l$_" } '', '#', 'b', '##', 'bb' } 'A' .. 'G';
my @modes = (10, 14, 15);

plan tests => scalar(@cases) + 2 * @keys * @modes * 3;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', @$args;
    is(join(' ', get_scale_notes(@$args)), $expected, "scale $label");
}

for my $mode (@modes) {
    for my $descending (0, 1) {
        for my $key (@keys) {
            my @notes   = get_scale_notes($key, $mode, $descending);
            my @offsets = get_scale_nums($mode);
            my $label   = "mode $mode key $key" . ($descending ? ' descending' : '');

            is(scalar @notes, 6, "$label: six notes");
            is($notes[0], $key, "$label: starts on the keynote");

            my $start   = pitch_class($key);
            my @wanted  = map { ($start + $_) % 12 } @offsets;
            @wanted = ($wanted[0], reverse @wanted[1 .. $#wanted]) if $descending;
            my @got     = map { pitch_class($_) // -1 } @notes;
            is_deeply(\@got, \@wanted, "$label: pitches");
        }
    }
}