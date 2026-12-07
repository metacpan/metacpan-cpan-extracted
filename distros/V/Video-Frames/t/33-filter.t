#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

require(File::Spec->catfile(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'frames.pl'));

my $state = 87;
sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

# Planes of 48 by 32, drawn by a written generator: noise about a slope,
# of several strengths, so that edges of every steepness are met.
sub planes {
    my ($strength) = @_;
    return join '', map {
        my $base = 40 + ($_ % 48) * 2 + int($_ / 48);
        my $v = $base + (drawn() % (2 * $strength + 1)) - $strength;
        chr($v < 0 ? 0 : $v > 255 ? 255 : $v);
    } 0 .. 48 * 32 * 3 / 2 - 1;
}

# The encoder's filter against the decoder's, which was written apart from
# it: the same planes, for every quantiser there is.
{
    my ($differ, $changed) = (0, 0);
    for my $qp (0 .. 51) {
        for my $strength (1, 3, 9, 30) {
            my $in = planes($strength);
            my $ours = Video::Frames::_filtered(0, $in, 48, 32, $qp);
            my $theirs = Video::Frames::_filtered(1, $in, 48, 32, $qp);
            $differ++ if $ours ne $theirs;
            $changed++ if $ours ne $in;
        }
    }
    is($differ, 0, 'the encoder\'s filter and the decoder\'s give the same planes at every quantiser from 0 to 51');
    cmp_ok($changed, '>', 100, "and in $changed of 208 cases the planes were changed by it");
}

# At a quantiser where the thresholds are nought, nothing is changed.
{
    my $in = planes(4);
    is(Video::Frames::_filtered(0, $in, 48, 32, $_), $in, "at QP $_ nothing is changed") for 0, 8, 15;
    isnt(Video::Frames::_filtered(0, $in, 48, 32, 16), $in, 'and at QP 16, the first with a threshold, something is');
}

# A flat frame is not changed.
{
    my $flat = chr(93) x (48 * 32 * 3 / 2);
    is(Video::Frames::_filtered(0, $flat, 48, 32, 40), $flat, 'a flat frame is not changed');
}

# Two flat halves that meet inside a block: the filter knows an edge of
# the picture from an edge of a block, and leaves the join alone.
{
    my $luma = join '', map { ($_ % 48) < 18 ? chr(60) : chr(190) } 0 .. 48 * 32 - 1;
    my $in = $luma . (chr(128) x (48 * 32 / 2));
    is(Video::Frames::_filtered(0, $in, 48, 32, 47), $in, 'two flat halves that meet inside a block are not smoothed across the join');
    # The same halves meeting at the edge of a block, a step small enough
    # to be the work of the quantiser: that is smoothed.
    $luma = join '', map { ($_ % 48) < 16 ? chr(100) : chr(108) } 0 .. 48 * 32 - 1;
    $in = $luma . (chr(128) x (48 * 32 / 2));
    my $out = Video::Frames::_filtered(0, $in, 48, 32, 36);
    isnt($out, $in, 'a small step at the edge of a macroblock is smoothed');
    my @row = unpack 'C*', substr $out, 0, 48;
    is("@row[ 0 .. 12 ]", join(' ', (100) x 13), 'no further than three samples to its left');
    is("@row[ 19 .. 47 ]", join(' ', (108) x 29), 'and three to its right');
    ok($row[15] > 100 && $row[16] < 108, 'with the samples beside it brought toward each other');
}

# Whole frames: with the filter on a frame is nearer the one that went in,
# or as near, at the qualities where blocks show. Measured for the owner.
{
    my %far;
    for my $quality (40, 70, 100) {
        for my $name (qw(blend discs slope ramp-down noise-8)) {
            my $frame = TestFrames::frame($name, 64, 48);
            my @on  = Video::Frames::_coded($frame, width => 64, height => 48, quality => $quality);
            my @off = Video::Frames::_coded($frame, width => 64, height => 48, quality => $quality, unfiltered => 1);
            $far{$quality}{on}  += $on[4];
            $far{$quality}{off} += $off[4];
            is($on[3], $off[3], "$name at quality $quality: the filter changes no byte that is coded but one field of the slice") if $quality == 70;
        }
        diag(sprintf 'quality %d: mean squared distance from the source %.3f with the filter off, %.3f with it on',
             $quality, map { $far{$quality}{$_} / (5 * 64 * 48 * 1.5) } qw(off on));
    }
    cmp_ok($far{40}{on}, '<', $far{40}{off}, 'at quality 40 the frames are nearer their source with the filter on');
}

done_testing;
