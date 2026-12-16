use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_notes get_scale_MIDI get_scale_offsets);

my @cases = (
    [['F##'],         'F## G## A## B# C## D## E##'],
    [['Fx'],          'F## G## A## B# C## D## E##'],
    [['fx'],          'F## G## A## B# C## D## E##'],
    [['Dbb'],         'Dbb Ebb Fb Gbb Abb Bbb Cb'],
    [['G#'],          'G# A# B# C# D# E# F##'],
    [['Cb'],          'Cb Db Eb Fb Gb Ab Bb'],
);

plan tests => scalar(@cases) + 3;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    is(join(' ', get_scale_notes(@$args)), $expected, join(',', @$args));
}

is_deeply(
    [get_scale_notes('Fx')],
    [get_scale_notes('F##')],
    'x is shorthand for ##'
);

is_deeply(
    { get_scale_offsets('Fx') },
    { get_scale_offsets('F##') },
    'offsets agree for Fx and F##'
);

is_deeply(
    [get_scale_MIDI('Fx', 4)],
    [get_scale_MIDI('F##', 4)],
    'MIDI agrees for Fx and F##'
);