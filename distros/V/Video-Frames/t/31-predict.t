#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(predict-reference.pl frames.pl);

my $state = 311;
sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

# The four cases of what is there: nothing, above only, left only, both
# (with the corner between them).
my @cases = ([ 'nothing', {} ], [ 'above only', { above => 1 } ], [ 'left only', { left => 1 } ],
             [ 'both', { above => 1, left => 1, corner => 1 } ]);

# Every one of the seventeen ways, by the encoder and by the decoder, each
# against the third making, for samples drawn by a written generator.
my %ways = (4 => 9, 16 => 4, 8 => 4);
my %reference = (4 => \&PredictReference::four, 16 => \&PredictReference::sixteen, 8 => \&PredictReference::eight);
for my $side (4, 16, 8) {
    for my $mode (0 .. $ways{$side} - 1) {
        my ($wrong_e, $wrong_d, $refused, $made) = (0, 0, 0, 0);
        for my $case (@cases) {
            my ($what, $has) = @$case;
            for my $try (1 .. 60) {
                my $kind = $try % 4;
                my $sample = sub { $kind == 0 ? drawn() % 256 : $kind == 1 ? (drawn() % 2 ? 255 : 0) : $kind == 2 ? 100 + drawn() % 8 : (drawn() % 3) * 127 };
                my @above = map { $sample->() } 1 .. ($side == 4 ? 8 : $side);
                my @left  = map { $sample->() } 1 .. $side;
                my $corner = $sample->();
                # Where a 4 by 4 block has nothing above and to its right
                # the fourth sample stands in for the four.
                my $right = $side == 4 && $try % 3;
                @above[ 4 .. 7 ] = ($above[3]) x 4 if $side == 4 && !$right;
                my @want = $reference{$side}->($mode, \@above, \@left, $corner, $has);
                my $there = ($has->{above} ? 1 : 0) | ($has->{left} ? 2 : 0) | ($has->{corner} ? 4 : 0);
                my @encoder = Video::Frames::_predict($side, $mode, pack('C*', @above), pack('C*', @left), $corner, $there);
                # For the decoder a picture is made with the block inside
                # it and its neighbours round it.
                my $stride = 2 * $side + 8;
                my @picture = (77) x ($stride * ($side + 2));
                my $at = $stride + 1;
                $picture[ $at - $stride - 1 ] = $corner;
                $picture[ $at - $stride + $_ ] = $above[$_] for 0 .. $#above;
                $picture[ $at + $_ * $stride - 1 ] = $left[$_] for 0 .. $side - 1;
                my @decoder = Video::Frames::_dpredict($side, $mode, pack('C*', @picture), $stride, $at, $there | ($right ? 8 : 0));
                if (!@want) {
                    $refused++;
                    $wrong_e++ if @encoder;
                    $wrong_d++ if @decoder;
                } else {
                    $made++;
                    $wrong_e++ if "@encoder" ne "@want";
                    $wrong_d++ if "@decoder" ne "@want";
                }
            }
        }
        is($wrong_e, 0, "the encoder's way $mode of $side by $side is the third making's, $made times made and $refused refused");
        is($wrong_d, 0, 'and so is the decoder\'s');
    }
}
is_deeply([ Video::Frames::_predict(4, 9, "\0" x 8, "\0" x 4, 0, 7) ], [], 'a tenth way of 4 by 4 is no way');
is_deeply([ Video::Frames::_predict(16, 4, "\0" x 16, "\0" x 16, 0, 7) ], [], 'nor is a fifth of 16 by 16');

# The choice. A macroblock as _chosen gives it: kind (0 is 4 by 4, 1 is
# 16 by 16), the 16 by 16 way, the colour way, the pattern, the two costs,
# sixteen ways, and how many levels are not nought.
sub chosen {
    my ($name, $width, $height, @how) = @_;
    my @all = Video::Frames::_chosen(TestFrames::frame($name, $width, $height), width => $width, height => $height, @how);
    my $rebuilt = pop @all;
    return (\@all, $rebuilt);
}

{
    my ($mbs, $rebuilt) = chosen('flat-red', 64, 48);
    is(scalar @$mbs, 12, 'a frame of 64 by 48 is twelve macroblocks');
    is(scalar(grep { $_->[0] != 1 } @$mbs[ 1 .. 11 ]), 0, 'a frame of one flat colour: every macroblock after the first, which has the colour to say, is 16 by 16');
    is(scalar(grep { $_->[22] > 1 } @$mbs[ 1 .. 11 ]), 0, 'with at most one level that is not nought');
    cmp_ok(scalar(grep { $_->[22] == 0 && $_->[3] == 0 } @$mbs[ 1 .. 11 ]), '>=', 8, 'and most of them with none, and an empty pattern');
    is($mbs->[0][1], 2, 'the first macroblock has nothing above or to its left: of the 16 by 16 ways only DC is open to it');
    # A grey whose three planes are all 128, which is what a block with no
    # neighbours is predicted as.
    my @flat = Video::Frames::_chosen(pack('C4', 130, 130, 130, 255) x 256, width => 16, height => 16);
    is($flat[0][0], 1, 'a frame that is 128 in every plane is 16 by 16');
    is($flat[0][22], 0, 'predicted exactly as 128, with no level at all');
    is($flat[0][4], 0, 'at no cost');
    is($flat[1], chr(128) x 384, 'and rebuilt as it was');
}
{
    my ($across) = chosen('ramp-across', 64, 48, quality => 100);
    my ($down)   = chosen('ramp-down', 64, 48, quality => 100);
    my ($slope)  = chosen('slope', 64, 48, quality => 100);
    # In the middle of each, where both neighbours are there. A ramp across
    # is the same down every column, so the row above predicts it: the
    # vertical way. A ramp down is the same along every row: the
    # horizontal way.
    is($across->[5][0], 1, 'a ramp across is predicted 16 by 16');
    ok($across->[5][1] == 0 || $across->[5][1] == 3, 'vertically, or by the plane that a ramp also is');
    ok($down->[5][1] == 1 || $down->[5][1] == 3, 'a ramp down horizontally, or by the plane');
    is($slope->[5][1], 3, 'and a slope both ways by the plane');
    is(scalar(grep { $_->[0] == 1 && $_->[1] == 1 } @$across[ 4 .. 11 ]), 0, 'a ramp across is never predicted horizontally where it has a neighbour above');
    is(scalar(grep { $_->[0] == 1 && $_->[1] == 0 } @$down[ 5 .. 7, 9 .. 11 ]), 0, 'nor a ramp down vertically where it has one to its left');
}

# Two ways of equal cost: the lower number is written. Above and left are
# the same flat colour, so vertical, horizontal and DC all cost the same.
{
    my ($mbs) = chosen('flat-red', 32, 32);
    is($mbs->[3][1], 0, 'of three ways that cost the same, the one of the lowest number is taken');
    is($mbs->[1][1], 1, 'and with nothing above, horizontal before DC');
    is($mbs->[3][2], 0, 'and the colour planes take their first way too');
}

# Rebuilt samples stay samples for frames of the extremes, and a macroblock
# chosen twice is chosen the same.
for my $name (qw(chequer noise-255 edges bars)) {
    my ($first, $rebuilt) = chosen($name, 48, 32, quality => 30);
    my ($second, $again) = chosen($name, 48, 32, quality => 30);
    is_deeply($second, $first, "$name: a frame chosen twice is chosen the same");
    is($again, $rebuilt, 'and rebuilt the same');
    is(length $rebuilt, 48 * 32 * 3 / 2, 'to planes of its size');
}
{
    my ($mbs) = chosen('edges', 64, 48, quality => 80);
    cmp_ok(scalar(grep { $_->[0] == 0 } @$mbs), '>', 0, 'text-like edges are coded with 4 by 4 macroblocks');
    my ($four) = grep { $_->[0] == 0 } @$mbs;
    cmp_ok($four->[5], '<', $four->[4], 'each where 4 by 4, with its charges, costs less than 16 by 16');
    is(scalar(grep { $_ > 8 } map { @$_[ 6 .. 21 ] } @$mbs), 0, 'and every way of every block is one of the nine');
}

# The choices of six test frames at three qualities, pinned once the
# charges had been measured: a digest of every macroblock's kind and ways.
{
    require Digest::SHA;
    my %pinned;
    my $said = '';
    for my $name (qw(blend discs edges noise-8 noise-64 ramp-down)) {
        for my $quality (40, 70, 100) {
            my ($mbs) = chosen($name, 64, 48, quality => $quality);
            my $digest = substr Digest::SHA::sha256_hex(join ';', map { join ',', @$_[ 0 .. 3, 6 .. 21 ] } @$mbs), 0, 16;
            $pinned{"$name $quality"} = $digest;
        }
    }
    my %want = map { /^(\S+ \d+) (\S+)$/ ? ($1 => $2) : () } <DATA>;
    if (!%want) {
        diag("$_ $pinned{$_}") for sort keys %pinned;
    }
    is_deeply(\%pinned, \%want, 'the choices for six test frames at three qualities are as they were pinned');
}

done_testing;

__DATA__
blend 100 69f2dad752d40026
blend 40 0f7df8c4efede2c2
blend 70 c96a1031db80a3d2
discs 100 8ce16a96794b6da7
discs 40 446891db2ce32a18
discs 70 4c4b87433eaa2b7f
edges 100 945e8fa1f64d1e30
edges 40 b0d9af55429d4824
edges 70 63559ed181de1275
noise-64 100 366f9d164103f74d
noise-64 40 d4e55d4b2457e6e1
noise-64 70 f913acfee0a07180
noise-8 100 0876e8b25772a7a7
noise-8 40 c072215835adda50
noise-8 70 e19a1257a8f53ab1
ramp-down 100 c17f7e698235adb3
ramp-down 40 40680628621651f1
ramp-down 70 0d8d3130d7fa0ee8
