#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::BigInt;
use Video::Kaleidoscope;

sub fixed { Video::Kaleidoscope::_fixed(@_) }

# A generator of the test's own, the same on every perl.
my $state = 20261205;
sub step {
    $state = ($state * 16807) % 2147483647;
    return $state;
}
sub drawn {
    my ($below) = @_;
    return step() % $below if $below <= 65536;
    my $high = step() % 65536;
    return ($high * 65536 + step() % 65536) % $below;
}

# The sine table, made again here in whole numbers by the sine's own
# series, each value held to 120 bits before it is rounded.
my $bits = Math::BigInt->new(2)->bpow(120);
my $pi   = Math::BigInt->new('3141592653589793238462643383279502884197169399375105820974944592')
    ->bmul($bits)->bdiv(Math::BigInt->new(10)->bpow(63));

sub rounded_down { return floor_of(@_) }

sub sine_of {
    my ($upper, $lower) = @_;
    # The sine of pi times upper over lower, times 2 to the 120th.
    my $x = rounded_down($pi * $upper, Math::BigInt->new($lower));
    my $square = rounded_down($x * $x, $bits);
    my ($sum, $term, $k) = ($x->copy, $x->copy, 1);
    until ($term->is_zero) {
        $term = rounded_down($term * $square, $bits * (2 * $k) * (2 * $k + 1))->bneg;
        $sum += $term;
        $k++;
    }
    return $sum;
}

sub half_up {
    my ($sine, $shift) = @_;
    my $unit = Math::BigInt->new(2)->bpow($shift);
    return rounded_down($sine + $unit / 2, $unit)->numify;
}

{
    my @differ;
    for my $i (0 .. 1024) {
        my $want = half_up(sine_of($i, 2048), 90);
        push @differ, "$i: " . fixed('table', $i) . " and should be $want" unless fixed('table', $i) == $want;
    }
    ok(!@differ, 'every value of the sine table is the sine, rounded half up') or diag join "\n", @differ[ 0 .. ($#differ > 5 ? 5 : $#differ) ];
    is(fixed('table', 0), 0, 'its first is nought');
    is(fixed('table', 1024), 1073741824, 'and its last is one');
    is(fixed('table', 512), 759250125, 'and its middle is the sine of an eighth of a turn');
}

# A sine between two values of the table is on the straight line between
# them, which is under the curve. How far under was measured: the most is
# 316 parts in 2 to the 30th, and never a part over.
{
    my ($most_under, $most_over, $outside) = (0, 0, 0);
    my $two_pi = 8 * atan2(1, 1);
    for (1 .. 100_000) {
        my $turn = drawn(4294967296);
        my $true = sin($turn / 4294967296 * $two_pi) * 1073741824;
        my $got  = fixed('sin', $turn);
        my $size = abs($true) - abs($got);
        $most_under = $size if $size > $most_under;
        $most_over = -$size if -$size > $most_over;
        $outside++ if abs($got) > 1073741824;
    }
    cmp_ok($most_under, '<=', 317, '100,000 sines are no more than 317 parts in 2 to the 30th under the true sine');
    cmp_ok($most_over, '<=', 1, 'and no more than a part over it');
    is($outside, 0, 'and none is past one');
    note "most under $most_under, most over $most_over";
}

# The same against the series, so that the sine of this perl is not all
# that the last check rests on.
{
    my $far = 0;
    for (1 .. 200) {
        my $turn = drawn(1073741824);
        my $want = half_up(sine_of($turn, 2147483648), 90);
        $far++ if abs($want - fixed('sin', $turn)) > 317;
    }
    is($far, 0, 'and 200 of them against the series in whole numbers');
}

is(fixed('sin', 0), 0, 'the sine of nought is nought');
is(fixed('sin', 1073741824), 1073741824, 'the sine of a quarter turn is one');
is(fixed('sin', 2147483648), 0, 'the sine of half a turn is nought');
is(fixed('sin', 3221225472), -1073741824, 'the sine of three quarters is minus one');
is(fixed('cos', 0), 1073741824, 'the cosine of nought is one');
is(fixed('cos', 1073741824), 0, 'the cosine of a quarter turn is nought');
is(fixed('cos', 2147483648), -1073741824, 'the cosine of half a turn is minus one');

{
    my ($differ, $mirror, $shifted) = (0, 0, 0);
    for (1 .. 10_000) {
        my $turn = drawn(4294967296);
        my $half = ($turn + 2147483648) % 4294967296;
        $differ++ unless fixed('sin', $turn) == -fixed('sin', $half);
        $mirror++ unless fixed('sin', $turn) == -fixed('sin', (4294967296 - $turn) % 4294967296);
        $shifted++ unless fixed('cos', $turn) == fixed('sin', ($turn + 1073741824) % 4294967296);
    }
    is($differ, 0, 'the sine of a turn and of that turn and a half are each other\'s negative for 10,000 turns');
    is($mirror, 0, 'and so are the sine of a turn and of the turn the other way');
    is($shifted, 0, 'and the cosine is the sine a quarter turn on');
}

# Multiply and divide: 16.16, rounded half up, and held to 32 bits.
sub held {
    my ($n) = @_;
    return 2147483647 if $n > 2147483647;
    return -2147483648 if $n < -2147483648;
    return $n->numify;
}

sub floor_of {
    my ($top, $bottom) = map { Math::BigInt->new($_) } @_;
    # Rounded down, whichever way this Math::BigInt divides a number
    # below nought: older ones round toward nought.
    ($top, $bottom) = (-$top, -$bottom) if $bottom < 0;
    if ($top >= 0) {
        my ($quotient) = $top->copy->bdiv($bottom);
        return $quotient;
    }
    my ($above) = (-$top + $bottom - 1)->bdiv($bottom);
    return -$above;
}

sub mul_by_hand {
    my ($a, $b) = map { Math::BigInt->new($_) } @_;
    return held(floor_of($a * $b + 32768, Math::BigInt->new(65536)));
}

sub div_by_hand {
    my ($a, $b) = map { Math::BigInt->new($_) } @_;
    return 0 if $b->is_zero;
    my ($top, $bottom) = ($a * 131072, $b * 2);
    ($top, $bottom) = (-$top, -$bottom) if $bottom < 0;
    return held(floor_of($top + $b->copy->babs, $bottom));
}

sub by_sine_by_hand {
    my ($a, $b) = map { Math::BigInt->new($_) } @_;
    return held(floor_of($a * $b + 536870912, Math::BigInt->new(1073741824)));
}

{
    is(floor_of(Math::BigInt->new(-7), Math::BigInt->new(2)), -4, 'the test\'s own division rounds down');
    my @extremes = (0, 1, -1, 2, -2, 32767, 32768, -32768, 65535, 65536, -65536, 98304, -98304, 2147483647, -2147483648, -2147483647);
    my @pairs = map { my $a = $_; map { [ $a, $_ ] } @extremes } @extremes;
    for (1 .. 10_000) {
        my $wide = (16, 20, 24, 32)[ drawn(4) ];
        my @pair = map { drawn(2 ** $wide) - 2 ** ($wide - 1) } 1, 2;
        push @pairs, \@pair;
    }
    my (%wrong, %count);
    for my $pair (@pairs) {
        for my $what ([ mul => \&mul_by_hand ], [ div => \&div_by_hand ], [ by_sine => \&by_sine_by_hand ]) {
            my ($name, $by_hand) = @$what;
            $count{$name}++;
            my ($got, $want) = (fixed($name, @$pair), $by_hand->(@$pair));
            push @{ $wrong{$name} }, "@$pair gives $got and should give $want" unless $got == $want;
        }
    }
    for my $name (qw(mul div by_sine)) {
        ok(!$wrong{$name}, "$name for $count{$name} pairs, with the extremes and each sign of each")
            or diag join "\n", @{ $wrong{$name} }[ 0 .. ($#{ $wrong{$name} } > 5 ? 5 : $#{ $wrong{$name} }) ];
    }
    is(fixed('mul', 98304, 131072), 196608, 'one and a half times two is three');
    is(fixed('mul', 1, 32768), 1, 'a half of the least part rounds up');
    is(fixed('mul', -1, 32768), 0, 'and a half of the least part under nought rounds up to nought');
    is(fixed('div', 65536, 196608), 21845, 'one over three');
    is(fixed('div', 1, 131072), 1, 'half a part rounds up');
    is(fixed('div', -1, 131072), 0, 'and under nought it rounds up to nought');
    is(fixed('div', 65536, 0), 0, 'a division by nought is nought');
    is(fixed('div', 2147483647, 1), 2147483647, 'what is too large is the largest');
    is(fixed('div', -2147483647, 1), -2147483648, 'and what is too far under is the least');
}

# The square root, rounded down.
{
    sub root {
        my $hex = Math::BigInt->new($_[0])->as_hex;
        $hex =~ s/^0x//;
        return fixed('root', $hex);
    }
    my $wrong = 0;
    for (1 .. 10_000) {
        my $n = Math::BigInt->new(drawn(4294967296));
        $n = Math::BigInt->new(drawn(65536)) if $_ % 4 == 0;
        my $square = $n * $n;
        $wrong++ unless root($square) == $n;
        $wrong++ unless $n == 0 || root($square - 1) == $n - 1;
        $wrong++ unless root($square + 1) == ($n == 0 ? 1 : $n);
    }
    is($wrong, 0, 'the root of a square, of one less and of one more, for 10,000 numbers');
    is(root(0), 0, 'the root of nought');
    is(root(1), 1, 'of 1');
    is(root(2), 1, 'of 2');
    is(root(3), 1, 'of 3');
    is(root(4), 2, 'of 4');
    is(root('18446744073709551615'), 4294967295, 'and of the largest 64 bits hold');
    is(root('18446744065119617025'), 4294967295, 'which is the root of its own square too');
    is(root('18446744065119617024'), 4294967294, 'and one less is one less');
}

# How far through the loop a frame is.
{
    for my $frames (30, 300, 301) {
        is(fixed('phase', 0, $frames), 0, "the first of $frames frames is at nought");
        is(fixed('phase', $frames / 2, $frames), 2147483648, 'and the middle one is half way') unless $frames % 2;
        my ($falls, $last) = (0, -1);
        my @wrong;
        for my $n (0 .. $frames - 1) {
            my $phase = fixed('phase', $n, $frames);
            $falls++ if $phase <= $last;
            $last = $phase;
            my $want = floor_of(Math::BigInt->new($n) * 4294967296, Math::BigInt->new($frames));
            push @wrong, $n unless $phase == $want;
        }
        is($falls, 0, 'it rises with every frame');
        ok(!@wrong, 'and is the frame times a turn over the count, rounded down');
        is(fixed('phase', $frames, $frames), 0, 'the frame after the last is the first again');
        is(fixed('phase', $frames + 7, $frames), fixed('phase', 7, $frames), 'and seven after it is the seventh');
    }
    is(fixed('phase', 5, 0), 0, 'a loop of no frames is at nought');
    is(fixed('phase', 4294967295, 4294967295), 0, 'and the largest numbers are no trouble');
}

done_testing;
