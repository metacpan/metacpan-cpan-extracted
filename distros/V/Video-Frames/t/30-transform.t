#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

require(File::Spec->catfile(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'transform-reference.pl'));

my $state = 5121990;
sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

sub door { my ($what, $qp, @in) = @_; return Video::Frames::_transform($what, $qp, @in) }

# Blocks: all 255, all -255, a single 255 in each of the 16 places, a
# chequer, and 10,000 drawn by a written generator.
my @blocks = ([ (255) x 16 ], [ (-255) x 16 ], [ (0) x 16 ], [ map { ($_ + int($_ / 4)) % 2 ? 255 : -255 } 0 .. 15 ]);
for my $place (0 .. 15) {
    my @one = (0) x 16;
    $one[$place] = 255;
    push @blocks, [@one];
}
push @blocks, [ map { drawn() % 511 - 255 } 0 .. 15 ] for 1 .. 10000;

{
    my %wrong = map { $_ => 0 } qw(forward4 inverse4 quantise quantise_dc restore dc16_forward dc16_inverse dc2_forward dc2_inverse counted);
    my $n = 0;
    for my $block (@blocks) {
        my $qp = $n++ % 52;
        my @forward = door('forward4', 0, @$block);
        $wrong{forward4}++ if "@forward" ne join ' ', TransformReference::forward4(@$block);
        my @levels = door('quantise', $qp, @forward);
        my $count = pop @levels;
        $wrong{quantise}++ if "@levels" ne join ' ', TransformReference::quantise($qp, 0, @forward);
        $wrong{counted}++ if $count != grep { $_ } @levels;
        my @back = door('restore', $qp, @levels);
        $wrong{restore}++ if "@back" ne join ' ', TransformReference::restore($qp, @levels);
        $wrong{inverse4}++ if join(' ', door('inverse4', 0, @back)) ne join ' ', TransformReference::inverse4(@back);
        # The same block as the sixteen DC coefficients of a macroblock,
        # as large as they come: sixteen times a sample.
        my @dc = map { $_ * 16 } @$block;
        my @dc_forward = door('dc16_forward', 0, @dc);
        $wrong{dc16_forward}++ if "@dc_forward" ne join ' ', TransformReference::dc16_forward(@dc);
        my @dc_levels = door('quantise_dc', $qp, @dc_forward);
        pop @dc_levels;
        $wrong{quantise_dc}++ if "@dc_levels" ne join ' ', TransformReference::quantise($qp, 1, @dc_forward);
        $wrong{dc16_inverse}++ if join(' ', door('dc16_inverse', $qp, @dc_levels)) ne join ' ', TransformReference::dc16_inverse($qp, @dc_levels);
        my @four = @dc[ 0 .. 3 ];
        my @four_forward = door('dc2_forward', 0, @four);
        $wrong{dc2_forward}++ if "@four_forward" ne join ' ', TransformReference::dc2_forward(@four);
        my @four_levels = (door('quantise_dc', $qp, @four_forward))[ 0 .. 3 ];
        $wrong{dc2_inverse}++ if join(' ', door('dc2_inverse', $qp, @four_levels)) ne join ' ', TransformReference::dc2_inverse($qp, @four_levels);
    }
    is($wrong{$_}, 0, "$_ agrees with the second making on every one of " . scalar(@blocks) . ' blocks') for sort keys %wrong;
}

# The way back for DC coefficients at every quantiser, where the left
# shift and the right shift with rounding meet.
{
    my ($wrong, $tried) = (0, 0);
    for my $qp (0 .. 51) {
        for my $levels ([ 1, (0) x 15 ], [ -1, (0) x 15 ], [ 3, -2, 1, 0, 7, -5, (0) x 10 ], [ (-9) x 16 ]) {
            # What comes back is kept in 16 bits, which is room for every
            # coefficient a block of samples has. Levels that would come
            # back larger are no block's, and are left out.
            my @want = TransformReference::dc16_inverse($qp, @$levels);
            next if grep { abs($_) > 32767 } @want;
            $tried++;
            $wrong++ if join(' ', door('dc16_inverse', $qp, @$levels)) ne "@want";
            $wrong++ if join(' ', door('dc2_inverse', $qp, @$levels[ 0 .. 3 ])) ne join ' ', TransformReference::dc2_inverse($qp, @$levels[ 0 .. 3 ]);
        }
    }
    cmp_ok($tried, '>=', 180, "$tried sets of DC levels were tried");
    is($wrong, 0, 'the way back for DC coefficients agrees at every quantiser from 0 to 51');
}

# A block of noughts stays noughts.
{
    my $wrong = 0;
    for my $qp (0 .. 51) {
        my @levels = door('quantise', $qp, (0) x 16);
        $wrong++ if pop @levels;
        $wrong++ if grep { $_ } @levels, door('restore', $qp, (0) x 16), door('inverse4', 0, (0) x 16), door('dc16_inverse', $qp, (0) x 16);
    }
    is($wrong, 0, 'a block of noughts stays noughts at every quantiser');
}

# With every level kept, a block comes back near where it began. The
# furthest at each quantiser was measured here first: it grows with the
# step of the quantiser, and what was measured is what is held.
{
    my (%far, $outside);
    for my $block (@blocks[ 0 .. 2019 ]) {
        for my $qp (12, 22, 32, 47) {
            my @levels = door('quantise', $qp, door('forward4', 0, @$block));
            pop @levels;
            my @back = door('inverse4', 0, door('restore', $qp, @levels));
            for my $i (0 .. 15) {
                my $d = abs($back[$i] - $block->[$i]);
                $far{$qp} = $d if $d > ($far{$qp} // 0);
            }
        }
    }
    diag("the furthest a sample comes back from where it began: " . join ', ', map { "QP $_: $far{$_}" } sort { $a <=> $b } keys %far);
    my %bound = (12 => 3, 22 => 11, 32 => 34, 47 => 197);
    cmp_ok($far{$_}, '<=', $bound{$_}, "at QP $_ a block comes back within $bound{$_} of each sample") for sort { $a <=> $b } keys %bound;
    cmp_ok($far{12}, '<', $far{47}, 'and nearer at a fine quantiser than at a coarse one');
}

# The colour quantiser.
is(join(' ', map { door('qp_chroma', $_) } 0 .. 51), join(' ', map { TransformReference::qp_chroma($_) } 0 .. 51),
   'the colour quantiser of every luma one is the standard\'s');

done_testing;
