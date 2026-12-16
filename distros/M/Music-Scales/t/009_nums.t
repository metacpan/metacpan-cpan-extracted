use strict;
use warnings;
use Test::More;
use Music::Scales qw(get_scale_nums);

my @cases = (
    [[1],           '0 2 4 5 7 9 11'],
    [[30],          '0 3 5 7 10'],
    [['bl'],        '0 3 5 6 7 10'],
    [['blues'],     '0 3 5 6 7 10'],
    [['mm'],        '0 2 3 5 7 9 11'],
    [['mm', 1],     '10 8 7 5 3 2 0'],
    [[1, 1],        '11 9 7 5 4 2 0'],
    [['hm'],        '0 2 3 5 7 8 11'],
    [['bogus'],     '0 2 4 5 7 9 11'],
    [[undef],       '0 2 4 5 7 9 11'],
    [[99],          '0 2 4 5 7 9 11'],
);

my @sizes = (7,7,7,7,7,7,7,7,7,6,5,12,8,6,6,7,4,3,7,7,7,7,7,7,7,5,5,5,5,5);

plan tests => scalar(@cases) + scalar(@sizes) + 1;

for my $case (@cases) {
    my ($args, $expected) = @$case;
    my $label = join ',', map { defined $_ ? $_ : 'undef' } @$args;
    is(join(' ', get_scale_nums(@$args)), $expected, "scale $label");
}

for my $n (1 .. @sizes) {
    my @nums = get_scale_nums($n);
    is(scalar @nums, $sizes[$n - 1], "scale $n has $sizes[$n - 1] notes");
}

my @no_args = get_scale_nums();
is(join(' ', @no_args), '0 2 4 5 7 9 11', 'no arguments defaults to major');