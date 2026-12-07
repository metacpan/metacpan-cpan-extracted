#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::BigInt;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'fold-reference.pl'));

# The tables every exact point rests on, made again here.

# Polynomials are lists of whole numbers, the lowest power first.
sub divided {
    my ($top, $bottom) = @_;
    my @rest = map { Math::BigInt->new($_) } @$top;
    my @quotient;
    for (my $at = $#rest; $at >= $#$bottom; $at--) {
        my ($q, $left) = $rest[$at]->copy->bdiv($bottom->[-1]);
        die 'a division that leaves something' unless $left->is_zero;
        $quotient[ $at - $#$bottom ] = $q;
        $rest[ $at - $#$bottom + $_ ] -= $q * $bottom->[$_] for 0 .. $#$bottom;
    }
    die 'a division that leaves something' if grep { !$_->is_zero } @rest;
    return \@quotient;
}

my %cyclotomic;
sub cyclotomic {
    my ($n) = @_;
    return $cyclotomic{$n} //= do {
        my $poly = [ map { Math::BigInt->new($_) } -1, (0) x ($n - 1), 1 ];
        $poly = divided($poly, cyclotomic($_)) for grep { $n % $_ == 0 } 1 .. $n - 1;
        $poly;
    };
}

is(join(' ', @{ cyclotomic(4) }), '1 0 1', 'the polynomial of 4 is x squared plus 1');
is(join(' ', @{ cyclotomic(12) }), '1 0 -1 0 1', 'the polynomial of 12 is x to the fourth less x squared plus 1');

my %rank = (4 => 2, 8 => 4, 12 => 4, 20 => 8, 28 => 12, 36 => 12, 44 => 20);
for my $n (sort { $a <=> $b } keys %rank) {
    my ($rank, @rest) = Video::Kaleidoscope::_ring($n);
    my @powers = splice @rest, 0, $n;
    my @sines  = @rest;
    is($rank, $rank{$n}, "a point of $n has $rank{$n} whole numbers");
    is(scalar @sines, 2 * $n, 'and there are twice as many sines as powers');

    my @phi = map { $_->numify } @{ cyclotomic($n) };
    is($#phi, $rank, 'which is the degree of its polynomial');
    my @now = (1, (0) x ($rank - 1));
    my @wrong;
    for my $k (0 .. $n - 1) {
        push @wrong, $k unless "@{ $powers[$k] }" eq "@now";
        my $top = pop @now;
        unshift @now, 0;
        $now[$_] -= $top * $phi[$_] for 0 .. $rank - 1;
    }
    ok(!@wrong, 'each power of z is what the polynomial brings it down to') or diag "powers @wrong";
    is("@now", join(' ', 1, (0) x ($rank - 1)), "and z to the $n is 1");

    # A wide sine is the sine times 2 to the 60th, to the nearest whole
    # number, in two parts.
    my @far;
    for my $m (0 .. 2 * $n - 1) {
        my ($high, $low) = split ' ', $sines[$m];
        my $held = Math::BigInt->new($high) * 1073741824 + $low;
        my $true = FoldReference::down(FoldReference::sine($m, $n) + Math::BigInt->new(2)->bpow(59), Math::BigInt->new(2)->bpow(60));
        push @far, "$m: $held and $true" unless $held == $true && $low >= 0 && $low < 1073741824;
    }
    ok(!@far, 'each wide sine is the sine to 60 bits, in two parts') or diag join "\n", @far[ 0 .. ($#far > 3 ? 3 : $#far) ];
}
is_deeply([ Video::Kaleidoscope::_ring(6) ], [], 'and there is no table for a number no arrangement has');

# Points, through a rosette of each N.
my $state = 4711;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

for my $n (2 .. 12) {
    my $ring = $n % 4 == 0 ? $n : $n % 2 == 0 ? 2 * $n : 4 * $n;
    my $rank = $rank{$ring};
    my @rosette = (0, $n, 0, drawn($ring), 0, 64);
    my ($back, $twice, $mirrored, $moved) = (0, 0, 0, 0);
    for (1 .. 50) {
        my @p = map { drawn(200_001) - 100_000 } 1 .. $rank;
        my @now = @p;
        @now = Video::Kaleidoscope::_point('turned', @rosette, @now, 1) for 1 .. $ring;
        $back++ unless "@now" eq "@p";
        my @all = Video::Kaleidoscope::_point('turned', @rosette, @p, $ring);
        $back++ unless "@all" eq "@p";
        my @conjugate = Video::Kaleidoscope::_point('conjugate', @rosette, @p);
        $moved++ if "@conjugate" eq "@p";
        $twice++ unless join(' ', Video::Kaleidoscope::_point('conjugate', @rosette, @conjugate)) eq "@p";
        for my $wall (0, 1) {
            my @image = Video::Kaleidoscope::_point('image', @rosette, @p, $wall);
            $mirrored++ unless join(' ', Video::Kaleidoscope::_point('image', @rosette, @image, $wall)) eq "@p";
        }
    }
    is($back, 0, "a rosette of $n: a point times z $ring times is the point");
    is($twice, 0, 'its conjugate taken twice is the point');
    is($mirrored, 0, 'and so is its image in a wall taken twice');
    cmp_ok($moved, '<', 50, 'and a conjugate is not the point itself');
}

# The centre of a pixel is x plus y times the square root of -1, by P1
# and P3.
{
    my @square = (0, 4, 0, 0, 0, 64);
    is_deeply([ Video::Kaleidoscope::_point('pixel', @square, 0, 0) ], [ -3780, 3780 ], 'the first pixel of a frame of 64 is up and to the left');
    is_deeply([ Video::Kaleidoscope::_point('pixel', @square, 63, 63) ], [ 3780, -3780 ], 'the last is down and to the right');
    is_deeply([ Video::Kaleidoscope::_point('pixel', @square, 32, 31) ], [ 60, 60 ], 'and the four at the middle are 60 units from it each way');
    my @twelve = (0, 3, 0, 0, 0, 64);
    is_deeply([ Video::Kaleidoscope::_point('pixel', @twelve, 40, 10) ], [ 1020, 0, 0, 2580 ], 'where N is 12 the square root of -1 is z cubed');
    my @twenty = (0, 5, 0, 0, 0, 64);
    is_deeply([ Video::Kaleidoscope::_point('pixel', @twenty, 40, 10) ], [ 1020, 0, 0, 0, 0, 2580, 0, 0 ], 'and where it is 20, z to the fifth');
    my @i = Video::Kaleidoscope::_point('turned', @twenty, 1, (0) x 7, 5);
    is_deeply([ Video::Kaleidoscope::_point('turned', @twenty, @i, 5) ], [ -1, (0) x 7 ], 'and that power of z squared is -1');
}

done_testing;
