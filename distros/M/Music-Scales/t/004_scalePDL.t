use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_PDL);

my @cases = (
    [['G',  4, 'hm'],        'g4 a4 bf4 c5 d5 ef5 fs5'],
    [['C#', 2, '30'],        'cs2 e2 fs2 gs2 b2'],
    [['F#', 5, '30'],        'fs5 a5 b5 cs6 e6'],
    [['F#', 5, '30', 1],     'fs6 e6 cs6 b5 a5'],
    [['Eb', 4],              'ef4 f4 g4 af4 bf4 c5 d5'],
    [['C',  4, 'major', 1],  'c5 b4 a4 g4 f4 e4 d4'],
);

plan tests => scalar @cases;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', map { defined $_ ? $_ : 'undef' } @$args;
    is(join(' ', get_scale_PDL(@$args)), $expected, $label);
}