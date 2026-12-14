package FoldReference;
use 5.010;
use strict;
use warnings;
use Math::BigInt;

# The fold worked out again, three ways that share nothing with the engine
# and little with one another.
#
# A rosette by the angle of a point: which of its 2n wedges the point is
# in is found from the wedges' edges, each held to 120 bits, and the fold
# is then one turn or one turn and a flip. No wall is reflected in.
#
# A rectangle and a 45-45-90 triangle by remainders, in whole numbers: no
# wall is in it at all.
#
# The two triangles with 60 degrees in them by reflecting, with every
# number held exactly as a whole number plus a whole number of square
# roots of 3, and the walls tried from the last to the first, which is
# the other way round from the engine.

my $BITS = 120;
my $ONE  = Math::BigInt->new(2)->bpow($BITS);
my $PI   = Math::BigInt->new('3141592653589793238462643383279502884197169399375105820974944592')
    ->bmul($ONE)->bdiv(Math::BigInt->new(10)->bpow(63));

sub down {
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

# The sine of pi times upper over lower, times 2 to the 120th, by its
# series, for an angle brought inside a quarter turn first.
sub sine {
    my ($upper, $lower) = @_;
    $upper %= 2 * $lower;
    return -sine($upper - $lower, $lower) if $upper > $lower;
    $upper = $lower - $upper if 2 * $upper > $lower;
    my $x = down($PI * $upper, $lower);
    my $square = down($x * $x, $ONE);
    my ($sum, $term, $k) = ($x->copy, $x->copy, 1);
    until ($term->is_zero) {
        $term = down($term * $square, $ONE * (2 * $k) * (2 * $k + 1))->bneg;
        $sum += $term;
        $k++;
    }
    return $sum;
}

sub cosine {
    my ($upper, $lower) = @_;
    return sine(2 * $upper + $lower, 2 * $lower);
}

sub half_up {
    my ($top, $bottom) = @_;
    return down($top * 2 + $bottom, $bottom * 2)->numify;
}

# Where the centre of a pixel is, in units, by P1.
sub pixel {
    my ($side, $i, $j) = @_;
    return (60 * (2 * $i + 1 - $side), 60 * ($side - 1 - 2 * $j));
}

# ---- a rosette, by the angle -------------------------------------------------

my %edges;
my $NEAR = Math::BigInt->new(2)->bpow(60);

# The wedge a point is in, counted round from the first wall, whether it is
# on an edge of that wedge, and its cell point: (wedge, on, u, v).
sub rosette {
    my ($n, $ring, $turn, $side, $i, $j) = @_;
    my ($x, $y) = pixel($side, $i, $j);
    my $edges = $edges{"$n $ring $turn"} //= [
        map { [ cosine($turn * $n + $_ * $ring, $ring * $n), sine($turn * $n + $_ * $ring, $ring * $n) ] } 0 .. 2 * $n
    ];
    my $across = sub { my ($k) = @_; $edges->[$k][0] * $y - $edges->[$k][1] * $x };
    my $along  = sub { my ($k) = @_; $edges->[$k][0] * $x + $edges->[$k][1] * $y };
    # A guess from a rounded angle, which the edges then correct. A side is
    # never decided by the guess.
    my $pi = 4 * atan2(1, 1);
    my $angle = atan2($y, $x) - $turn * $pi / $ring;
    $angle += 2 * $pi while $angle < 0;
    my $wedge = int($angle / ($pi / $n)) % (2 * $n);
    for (1 .. 4 * $n) {
        if ($across->($wedge) < -$NEAR) {
            $wedge = ($wedge - 1) % (2 * $n);
        } elsif ($across->($wedge + 1) > $NEAR) {
            $wedge = ($wedge + 1) % (2 * $n);
        } else {
            last;
        }
    }
    my $on = ($across->($wedge)->copy->babs <= $NEAR || $across->($wedge + 1)->copy->babs <= $NEAR) ? 1 : 0;
    my $length = $ONE * 60 * $side;
    # An even wedge is turned back onto the first. An odd one is flipped
    # in its further edge and then turned back.
    my ($u, $v) = $wedge % 2
        ? (half_up($along->($wedge + 1) * 65536, $length), half_up(-$across->($wedge + 1) * 65536, $length))
        : (half_up($along->($wedge) * 65536, $length), half_up($across->($wedge) * 65536, $length));
    return ($wedge, $on, $u, $v);
}

# ---- a rectangle and a 45-45-90 triangle, by remainders ------------------------

sub folded_in {
    my ($x, $length) = @_;
    $x %= 2 * $length;
    return $x > $length ? 2 * $length - $x : $x;
}

# The fold of a pixel as the two whole numbers the engine holds for it.
# kind 1 is a rectangle of wide by high and kind 2 a triangle of wide.
sub by_remainders {
    my ($kind, $wide, $high, $turn, $corner, $side, $i, $j) = @_;
    my ($x, $y) = pixel($side, $i, $j);
    $high = $wide if $kind == 2;
    my @corners = $kind == 1 ? ([ 0, 0 ], [ $wide, 0 ], [ $wide, $high ], [ 0, $high ]) : ([ 0, 0 ], [ $wide, 0 ], [ $wide, $wide ]);
    my $quarters = $turn / 2;
    # Into the cell's own frame: turned back, and its corner put back.
    ($x, $y) = ($y, -$x) for 1 .. $quarters;
    $x += $corners[$corner][0];
    $y += $corners[$corner][1];
    ($x, $y) = (folded_in($x, $wide), folded_in($y, $high));
    ($x, $y) = ($y, $x) if $kind == 2 && $y > $x;
    $x -= $corners[$corner][0];
    $y -= $corners[$corner][1];
    ($x, $y) = (-$y, $x) for 1 .. $quarters;
    return ($x, $y);
}

# ---- the triangles of 60 degrees, exactly --------------------------------------

# A number is [a, b]: a plus b square roots of 3. Coordinates are held
# doubled, so that every one is of that kind.
sub plus  { [ $_[0][0] + $_[1][0], $_[0][1] + $_[1][1] ] }
sub minus { [ $_[0][0] - $_[1][0], $_[0][1] - $_[1][1] ] }
sub by    { [ $_[0][0] * $_[1][0] + 3 * $_[0][1] * $_[1][1], $_[0][0] * $_[1][1] + $_[0][1] * $_[1][0] ] }
sub halved {
    my ($n) = @_;
    die 'a point that is not of the kind' if $n->[0] % 2 || $n->[1] % 2;
    return [ $n->[0] / 2, $n->[1] / 2 ];
}
sub sign {
    my ($a, $b) = @{ $_[0] };
    return 0 if !$a && !$b;
    return $a > 0 || $b > 0 ? 1 : -1 if $a >= 0 && $b >= 0 || $a <= 0 && $b <= 0;
    my $larger = $a * $a <=> 3 * $b * $b;
    die 'a square root of 3 that is a fraction' unless $larger;
    return $larger > 0 ? ($a > 0 ? 1 : -1) : ($b > 0 ? 1 : -1);
}

# Twice the cosine and twice the sine of k times 30 degrees.
my @twice = ([ 2, 0 ], [ 0, 1 ], [ 1, 0 ], [ 0, 0 ], [ -1, 0 ], [ 0, -1 ], [ -2, 0 ], [ 0, -1 ], [ -1, 0 ], [ 0, 0 ], [ 1, 0 ], [ 0, 1 ]);
sub cosine_30 { $twice[ $_[0] % 12 ] }
sub sine_30   { $twice[ ($_[0] - 3) % 12 ] }

sub turned_30 {
    my ($p, $k) = @_;
    return [
        halved(minus(by(cosine_30($k), $p->[0]), by(sine_30($k), $p->[1]))),
        halved(plus(by(sine_30($k), $p->[0]), by(cosine_30($k), $p->[1]))),
    ];
}

# A triangle's corners and walls: kind 3 is 60-60-60 and kind 4 is 30-60-90.
sub triangle {
    my ($kind, $length, $turn, $corner) = @_;
    my @corners = $kind == 3
        ? ([ [ 0, 0 ], [ 0, 0 ] ], [ [ 2 * $length, 0 ], [ 0, 0 ] ], [ [ $length, 0 ], [ 0, $length ] ])
        : ([ [ 0, 0 ], [ 0, 0 ] ], [ [ 2 * $length, 0 ], [ 0, 0 ] ], [ [ 2 * $length, 0 ], [ 0, 2 * $length / 3 ] ]);
    my @walls = $kind == 3 ? ([ 0, 0 ], [ 4, 0 ], [ 8, 1 ]) : ([ 0, 0 ], [ 2, 0 ], [ 6, 1 ]);
    @corners = map { turned_30($_, $turn / 2) } @corners;
    my $placed = $corners[$corner];
    @corners = map { [ minus($_->[0], $placed->[0]), minus($_->[1], $placed->[1]) ] } @corners;
    my @made;
    for my $wall (@walls) {
        my ($steps, $through) = @$wall;
        my %w = (k => ($steps + $turn) / 2, through => $corners[$through]);
        # Its inside is where the corners that are not on it are.
        my $sum = [ 0, 0 ];
        $sum = plus($sum, distance(\%w, $_)) for @corners;
        $w{inside} = sign($sum);
        push @made, \%w;
    }
    return { corners => \@corners, walls => \@made };
}

# Four times how far a point is from a wall, with its sign.
sub distance {
    my ($w, $p) = @_;
    my ($dx, $dy) = (minus($p->[0], $w->{through}[0]), minus($p->[1], $w->{through}[1]));
    return minus(by(cosine_30($w->{k}), $dy), by(sine_30($w->{k}), $dx));
}

sub image {
    my ($w, $p) = @_;
    my ($dx, $dy) = (minus($p->[0], $w->{through}[0]), minus($p->[1], $w->{through}[1]));
    my ($c, $s) = (cosine_30(2 * $w->{k}), sine_30(2 * $w->{k}));
    return [
        plus($w->{through}[0], halved(plus(by($c, $dx), by($s, $dy)))),
        plus($w->{through}[1], halved(minus(by($s, $dx), by($c, $dy)))),
    ];
}

# The fold of a pixel as the four whole numbers the engine holds for it,
# and how many images were taken.
sub by_reflecting {
    my ($cell, $side, $i, $j) = @_;
    my ($x, $y) = pixel($side, $i, $j);
    my $p = [ [ 2 * $x, 0 ], [ 2 * $y, 0 ] ];
    my $taken = 0;
    TAKE: while (1) {
        for my $w (reverse @{ $cell->{walls} }) {
            next unless sign(distance($w, $p)) * $w->{inside} < 0;
            $p = image($w, $p);
            die 'a fold that does not end' if ++$taken > 100_000;
            next TAKE;
        }
        last;
    }
    # Twice x is (2 c0 + c2) + c1 roots of 3, and twice y is
    # (c1 + 2 c3) + c2 roots of 3.
    my ($c1, $c2) = ($p->[0][1], $p->[1][1]);
    my ($c0, $c3) = (($p->[0][0] - $c2) / 2, ($p->[1][0] - $c1) / 2);
    return ($taken, $c0, $c1, $c2, $c3);
}

1;
