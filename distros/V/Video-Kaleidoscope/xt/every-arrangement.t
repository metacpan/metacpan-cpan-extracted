#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Kaleidoscope;

# Every arrangement of mirrors a seed can choose, and there are 1,472 of
# them, has the fold of every pixel worked out at 64 and at 180 a side.
# None is refused, and none comes near the most images a fold may take.
#
# KALEIDOSCOPE_EVERY_SIZE names another size to do the same at. At 1080 it
# takes minutes.

my @sizes = $ENV{KALEIDOSCOPE_EVERY_SIZE} ? ($ENV{KALEIDOSCOPE_EVERY_SIZE}) : (64, 180);
my @parts = ([ 1, 2 ], [ 2, 5 ], [ 1, 3 ], [ 1, 4 ], [ 1, 5 ], [ 1, 6 ]);
my @forms = ([ 1, 1 ], [ 3, 4 ], [ 2, 3 ], [ 1, 2 ]);

# The arrangement a choice makes at a size, as the engine makes it:
# kind, two lengths, turn and corner.
sub arrangements {
    my ($side) = @_;
    my (@made, %seen);
    for my $n (2 .. 12) {
        my $ring = $n % 4 == 0 ? $n : $n % 2 == 0 ? 2 * $n : 4 * $n;
        push @made, [ 0, $n, 0, $_, 0 ] for 0 .. $ring - 1;
    }
    my $chosen = @made;
    for my $part (@parts) {
        for my $kind (1 .. 4) {
            my $ring = $kind <= 2 ? 4 : 12;
            my $length = Video::Kaleidoscope::_length_near($kind, $side, @$part);
            for my $turn (map { 2 * $_ } 0 .. $ring - 1) {
                for my $corner (0 .. ($kind == 1 ? 3 : 2)) {
                    if ($kind != 1) {
                        $chosen++;
                        push @made, [ $kind, $length, 0, $turn, $corner ];
                        next;
                    }
                    for my $form (@forms) {
                        my $shorter = int(($length * $form->[0] / $form->[1] + 60) / 120) * 120;
                        $shorter = 720 if $shorter < 720;
                        for my $tall (0, 1) {
                            $chosen++;
                            # Two choices may make one arrangement, and it
                            # is folded once.
                            my @is = (1, $length, $shorter, ($turn + 2 * $tall) % 8, $corner);
                            push @made, \@is unless $seen{"@is"}++;
                        }
                    }
                }
            }
        }
    }
    return ($chosen, @made);
}

for my $side (@sizes) {
    my ($chosen, @made) = arrangements($side);
    is($chosen, 200 + 768 + 72 + 216 + 216, "at $side a side a seed can choose 1,472 arrangements");
    my (@refused, @long);
    for my $is (@made) {
        my ($refused, $longest, $most) = Video::Kaleidoscope::_folds(@$is, $side);
        push @refused, "@$is" if $refused;
        push @long, "@$is: $longest of $most" if 2 * $longest > $most;
    }
    is_deeply(\@refused, [], 'the fold of every pixel of every one of them is worked out, ' . scalar(@made) . ' that differ')
        or diag join "\n", @refused[ 0 .. ($#refused > 9 ? 9 : $#refused) ];
    is_deeply(\@long, [], 'and none takes half the images it may');
}

# And what 10,000 seeds choose for themselves, made at 64 a side: none is
# refused.
unless ($ENV{KALEIDOSCOPE_EVERY_SIZE}) {
    my (@refused, %kinds);
    for my $seed (1 .. 10_000) {
        my $k = eval { Video::Kaleidoscope::kaleidoscope(colours => [ '#ff0044', '#ffd400', '#0b3d91' ], seed => "every $seed", size => 64, seconds => 1) };
        if ($k) {
            $kinds{ $k->about->{mirrors} }++;
        } else {
            push @refused, "every $seed: $@";
        }
    }
    is_deeply(\@refused, [], 'a kaleidoscope is made at 64 a side for each of 10,000 seeds') or diag join '', @refused[ 0 .. ($#refused > 4 ? 4 : $#refused) ];
    is(scalar keys %kinds, 5, 'of all five kinds of mirrors');
}

done_testing;
