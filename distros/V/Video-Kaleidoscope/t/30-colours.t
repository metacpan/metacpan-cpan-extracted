#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Kaleidoscope qw(kaleidoscope);

sub colour  { [ Video::Kaleidoscope::_colour(@_) ] }
sub weights { [ Video::Kaleidoscope::_weights(@_) ] }
sub sum     { my $sum = 0; $sum += $_ for @{ $_[0] }; $sum }

my $state = 30;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

# Colours as text.
is_deeply(colour('#fff'), [ 255, 255, 255 ], '#fff is white');
is_deeply(colour('fff'), [ 255, 255, 255 ], 'and so is fff');
is_deeply(colour('#FFAA00'), [ 255, 170, 0 ], '#FFAA00 is read');
is_deeply(colour('ffaa00'), [ 255, 170, 0 ], 'and ffaa00 is the same colour');
is_deeply(colour('#1a2'), [ 17, 170, 34 ], 'a colour of three digits has each digit doubled');
is_deeply(colour('#0b3d91'), [ 11, 61, 145 ], 'six digits are three bytes');
is_deeply(colour('AbCdEf'), [ 171, 205, 239 ], 'in letters of either size');
is_deeply(colour('000'), [ 0, 0, 0 ], 'and 000 is black');

is_deeply(colour($_->[0]), [], "$_->[1] is not a colour") for
    [ '', 'nothing' ], [ '#', 'a # alone' ], [ '#ffff', 'four digits' ], [ 'ff', 'two digits' ], [ '#fffffff', 'seven digits' ],
    [ 'gggggg', 'gggggg' ], [ 'red', 'red' ], [ 'fff ', 'a space after the digits' ], [ ' fff', 'a space before them' ],
    [ '##fff', 'two #' ], [ "fff\n", 'a newline after the digits' ], [ "ff\0", 'a zero byte among them' ], [ '#ffg', 'a letter past f' ],
    [ '0x0fff', 'a number in the way of C' ], [ "\x{ff}\x{ff}\x{ff}", 'three bytes that are no digits' ];

# How many may be given.
{
    my @sixteen = map { sprintf '#%02x%02x%02x', 16 * $_, 255 - 16 * $_, 8 * $_ } 0 .. 15;
    ok(!eval { kaleidoscope(colours => [ '#fff' ], seed => 1, size => 16, seconds => 1); 1 }, 'one colour is refused');
    like($@, qr/\Akaleidoscope: give from 2 to 16 colours at /, 'in words');
    ok(!eval { kaleidoscope(colours => [ @sixteen, '#000' ], seed => 1, size => 16, seconds => 1); 1 }, 'seventeen are refused');
    like($@, qr/\Akaleidoscope: give from 2 to 16 colours at /, 'in the same words');
    ok(!eval { kaleidoscope(colours => [], seed => 1, size => 16, seconds => 1); 1 }, 'and none');
    ok(eval { kaleidoscope(colours => [ '#fff', '#000' ], seed => 1, size => 16, seconds => 1); 1 }, 'two are taken') or diag $@;
    ok(eval { kaleidoscope(colours => \@sixteen, seed => 1, size => 16, seconds => 1); 1 }, 'and sixteen') or diag $@;
    ok(!eval { kaleidoscope(colours => [ '#fff', 'red' ], seed => 1, size => 16, seconds => 1); 1 }, 'a colour that is none is refused');
    like($@, qr/\Akaleidoscope: "red" is not a colour\. Write one as #rgb or #rrggbb at /, 'in words that say how one is written');
}

# A blend of two colours.
{
    my @short = grep { sum(weights('between', 5, 1, 3, $_)) != 65536 } 0 .. 256;
    is(scalar @short, 0, 'a blend of two sums to 65,536 at every part from 0 to 256');
    is_deeply(weights('between', 4, 1, 3, 0), [ 0, 65536, 0, 0 ], 'at 0 it is all the first');
    is_deeply(weights('between', 4, 1, 3, 256), [ 0, 0, 0, 65536 ], 'at 256 all the second');
    is_deeply(weights('between', 4, 1, 3, 64), [ 0, 49152, 0, 16384 ], 'and at 64 a quarter of the second');
    is_deeply(weights('between', 4, 2, 2, 100), [ 0, 0, 65536, 0 ], 'a blend of a colour with itself is that colour');
    is_deeply(weights('between', 4, 1, 3, 999), [ 0, 0, 0, 65536 ], 'and a part past 256 is 256');
}

# One set of weights laid over another.
sub mixed_by_hand {
    my ($under, $over, $cover) = @_;
    return [@$under] if $cover == 0;
    return [@$over] if $cover >= 256;
    my @made = map { int(($under->[$_] * (256 - $cover) + $over->[$_] * $cover) / 256) } 0 .. $#$under;
    my $largest = 0;
    $made[$_] > $made[$largest] and $largest = $_ for 0 .. $#made;
    $made[$largest] += 65536 - sum(\@made);
    return \@made;
}

sub some_weights {
    my ($count) = @_;
    my @cuts = sort { $a <=> $b } map { drawn(65537) } 1 .. $count - 1;
    my @made = map { ($cuts[$_] // 65536) - ($_ ? $cuts[ $_ - 1 ] : 0) } 0 .. $count - 1;
    return \@made;
}

{
    my @under = (10000, 20000, 30000, 5536);
    my @over  = (0, 0, 65536, 0);
    is_deeply(weights('mix', 4, @under, @over, 0), \@under, 'a cover of 0 changes nothing');
    is_deeply(weights('mix', 4, @under, @over, 256), \@over, 'a cover of 256 leaves exactly what was laid over');
    is_deeply(weights('mix', 4, @under, @over, 128), [ 5000, 10000, 47768, 2768 ], 'a cover of 128 is half of each');

    # What the rounding leaves goes to the largest weight.
    is_deeply(weights('mix', 3, 21845, 21845, 21846, 65536, 0, 0, 1), [ 22017, 21759, 21760 ],
        'what the rounding leaves short goes to the largest weight');
    is(sum(weights('mix', 3, 21845, 21845, 21846, 65536, 0, 0, 1)), 65536, 'and the sum is whole again');
    # And to the earlier of two that are equal.
    is_deeply(weights('mix', 4, 16384, 16384, 16384, 16384, 16385, 16385, 16383, 16383, 1), [ 16386, 16384, 16383, 16383 ],
        'and to the earlier of two that are equal');
    is_deeply(mixed_by_hand([ 16384, 16384, 16384, 16384 ], [ 16385, 16385, 16383, 16383 ], 1), [ 16386, 16384, 16383, 16383 ],
        'as the same sum worked by hand says');

    my ($wrong, $short, $over_it, $tried) = (0, 0, 0, 0);
    for my $count (2, 3, 8, 16) {
        for (1 .. 2500) {
            my ($under, $over, $cover) = (some_weights($count), some_weights($count), drawn(257));
            my $got = weights('mix', $count, @$under, @$over, $cover);
            $tried++;
            $short++ unless sum($got) == 65536;
            $over_it++ if grep { $_ > 65536 || $_ < 0 } @$got;
            $wrong++ unless "@$got" eq "@{ mixed_by_hand($under, $over, $cover) }";
        }
    }
    is($short, 0, "$tried mixes at 2, 3, 8 and 16 colours all sum to 65,536");
    is($over_it, 0, 'no weight is over it or under nought');
    is($wrong, 0, 'and each is what the rule gives when worked by hand');
}

# Weights to bytes.
sub pixel_by_hand {
    my ($weights, $colours) = @_;
    my @made;
    for my $byte (0 .. 2) {
        my $total = 32768;
        $total += $weights->[$_] * $colours->[$_][$byte] for 0 .. $#$weights;
        push @made, int($total / 65536);
    }
    return [ @made, 255 ];
}

{
    is_deeply(weights('pixel', 2, 65536, 0, 11, 61, 145, 255, 212, 0), [ 11, 61, 145, 255 ], 'all of one colour is exactly that colour\'s bytes');
    is_deeply(weights('pixel', 2, 0, 65536, 11, 61, 145, 255, 212, 0), [ 255, 212, 0, 255 ], 'and all of the other is the other\'s');
    is_deeply(weights('pixel', 2, 32768, 32768, 0, 0, 0, 255, 255, 255), [ 128, 128, 128, 255 ], 'half black and half white is 128');
    is_deeply(weights('pixel', 2, 32768, 32768, 255, 255, 255, 255, 255, 255), [ 255, 255, 255, 255 ], 'half white and half white is white');
    is_deeply(weights('pixel', 3, 65534, 1, 1, 0, 0, 0, 255, 255, 255, 255, 255, 255), [ 0, 0, 0, 255 ], 'two parts of white in 65,536 of black are not seen');

    my ($wrong, $tried) = (0, 0);
    for my $count (2, 3, 8, 16) {
        for (1 .. 1250) {
            my $weights = some_weights($count);
            my @colours = map { [ drawn(256), drawn(256), drawn(256) ] } 1 .. $count;
            my $got = weights('pixel', $count, @$weights, map { @$_ } @colours);
            $tried++;
            $wrong++ unless "@$got" eq "@{ pixel_by_hand($weights, \@colours) }";
        }
    }
    is($wrong, 0, "$tried mixed pixels have the bytes their weights give when worked by hand");
}

done_testing;
