#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Digest::SHA ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub written { my ($name, $bytes) = @_; open my $out, '>:raw', path($name) or die; print {$out} $bytes; close $out; return path($name) }

my @names = TestFrames::names();

# Every test frame, at four qualities and three sizes, with the filter on
# and off and as plain samples: each frame of the file decodes to exactly
# the planes the encoder says a decoder will give.
for my $case ([ 64, 48, quality => 1 ], [ 64, 48, quality => 40 ], [ 64, 48 ], [ 64, 48, quality => 100 ],
              [ 16, 16, quality => 55 ], [ 70, 50, quality => 85 ], [ 64, 48, unfiltered => 1 ], [ 32, 32, plain => 1 ]) {
    my ($width, $height, @how) = @$case;
    my @frames = map { TestFrames::frame($_, $width, $height) } @names;
    my $path = path('ours.mp4');
    my @said = Video::Frames::_file($path, \@frames, width => $width, height => $height, @how);
    my $wrong = 0;
    for my $n (0 .. $#frames) {
        my @coded = Video::Frames::_coded($frames[$n], width => $width, height => $height, @how);
        my @read = Video::Frames::_decode($path, $n);
        $wrong++ if $read[0] != 0 || join('', @read[ 2 .. 4 ]) ne join('', @coded[ 0 .. 2 ]) || "@read[5, 6]" ne "$width $height";
    }
    is($wrong, 0, scalar(@frames) . " frames of $width by $height (@how): each decodes to exactly what the encoder rebuilt");
}

# Files this dist did not write: each frame decodes to the digest kept
# with it, which is of the planes another decoder gave.
{
    my $outside = File::Spec->catfile($here, 'data', 'outside');
    open my $list, '<', File::Spec->catfile($outside, 'manifest.txt') or die "no list of outside files: $!";
    my (%wrong, %frames);
    while (my $line = <$list>) {
        next unless $line =~ /^(\S+) (\d+) ([0-9a-f]{64})$/;
        my ($file, $number, $digest) = ($1, $2, $3);
        my @read = Video::Frames::_decode(File::Spec->catfile($outside, $file), $number);
        $frames{$file}++;
        $wrong{$file} //= 0;
        $wrong{$file}++ if $read[0] != 0 || Digest::SHA::sha256_hex(join '', @read[ 2 .. 4 ]) ne $digest;
    }
    close $list;
    is(scalar keys %frames, 2, 'two files that another encoder wrote');
    is($wrong{$_}, 0, "$_: every one of its $frames{$_} frames decodes to the planes another decoder gave") for sort keys %frames;
    my @index = Video::Frames::_index(File::Spec->catfile($outside, 'apple-70x50.mp4'));
    is("@index[ 2 .. 6 ]", '70 50 600 20 15', 'and its size, rate and count are read, with its moov after its frames');
}

# Frames asked for in a shuffled order come out the same.
{
    my @frames = map { TestFrames::frame($_, 48, 32) } @names;
    my $path = path('shuffled.mp4');
    Video::Frames::_file($path, \@frames, width => 48, height => 32);
    my $back = Video::Frames::reader($path);
    my @in_order = map { $back->frame($_) } 0 .. $#frames;
    my @order = (11, 3, 16, 0, 7, 7, 14, 1, 9, 2, 15, 5, 12, 4, 13, 6, 10, 8, 0, 16);
    is(scalar(grep { $back->frame($_) ne $in_order[$_] } @order), 0, 'frames asked for in a shuffled order come out as they do in order');
}

# A frame damaged: cut at every length, and with each byte changed in
# turn. An answer or planes every time. Three small frames.
{
    my @frames = map { TestFrames::frame($_, 16, 16) } qw(discs noise-24 edges);
    my $path = path('small.mp4');
    Video::Frames::_file($path, \@frames, width => 16, height => 16, quality => 80);
    my $bytes = Mp4Reference::slurp($path);
    my $f = Mp4Reference::read_file($path);
    my $stsz = index($bytes, 'stsz') + 16;
    my ($tried, $answered, $refused, $drawn) = (0, 0, 0, 0);
    for my $n (0 .. 2) {
        my ($place, $size) = ($f->{places}[$n], $f->{sizes}[$n]);
        # Each byte after the length changed three ways, in place.
        for my $at (4 .. $size - 1) {
            my $was = ord substr $bytes, $place + $at, 1;
            for my $to ($was ^ 0x01, $was ^ 0x80, $was ^ 0xFF) {
                my $changed = $bytes;
                substr($changed, $place + $at, 1) = chr $to;
                my @read = Video::Frames::_decode(written('damaged.mp4', $changed), $n);
                $tried++;
                $answered++ if defined $read[0];
                $read[0] ? $refused++ : $drawn++;
            }
        }
        # Cut at every length: the frame's length in the index, and the
        # length before its one unit, both made shorter.
        for my $length (4 .. $size - 1) {
            my $changed = $bytes;
            substr($changed, $stsz + 4 * $n, 4) = pack 'N', $length;
            substr($changed, $place, 4) = pack 'N', $length - 4;
            my @read = Video::Frames::_decode(written('damaged.mp4', $changed), $n);
            $tried++;
            $answered++ if defined $read[0];
            $read[0] ? $refused++ : $drawn++;
        }
    }
    is($answered, $tried, "three small frames, cut and changed $tried ways: an answer or planes every time");
    cmp_ok($refused, '>', $tried / 4, "$refused were refused");
    cmp_ok($drawn, '>', 0, "and $drawn were drawn, as a decoder draws what it is given");
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

# What is refused in an answer, each from a file made for it.
{
    my @frames = map { TestFrames::frame($_, 16, 16) } qw(discs bars);
    my $path = path('whole.mp4');
    Video::Frames::_file($path, \@frames, width => 16, height => 16);
    my $bytes = Mp4Reference::slurp($path);
    my $f = Mp4Reference::read_file($path);
    my $sps_at = index($bytes, $f->{sps});
    my $pps_at = index($bytes, $f->{pps}, $sps_at + length $f->{sps});
    my %made = (
        'a profile of 100' => sub { substr($_[0], $sps_at + 1, 1) = chr 100 },
        'a profile of 77' => sub { substr($_[0], $sps_at + 1, 1) = chr 77 },
        'a stream that says CABAC' => sub { substr($_[0], $pps_at + 1, 1) = chr(ord(substr $_[0], $pps_at + 1, 1) | 0x20) },
        'a sequence parameter set that is some other unit' => sub { substr($_[0], $sps_at, 1) = chr 0x68 },
        'a picture parameter set cut to its head' => sub { substr($_[0], $pps_at + 1, 3) = "\0\0\0" },
    );
    for my $what (sort keys %made) {
        my $changed = $bytes;
        $made{$what}->($changed);
        my @read = Video::Frames::_decode(written('refused.mp4', $changed), 0);
        is($read[0], 3, "$what is refused");
    }
    # A slice that is not intra: its type, the second number of its head,
    # made 0, which is a slice predicted from another frame.
    my $changed = $bytes;
    substr($changed, $f->{places}[0] + 5, 1) = chr 0xC8;
    my @read = Video::Frames::_decode(written('refused.mp4', $changed), 0);
    is($read[0], 3, 'a slice that is not intra is refused');
    is((Video::Frames::_decode(path('refused.mp4'), 1))[0], 0, 'and the frame after it, which is whole, is read');
    # A unit of text before the slice, as other encoders write: stepped over.
    my $text = pack('N', 20) . "\x06" . ('x' x 18) . "\x80";
    my $with = substr($bytes, 0, $f->{places}[1]) . $text . substr($bytes, $f->{places}[1]);
    my $stsz = index($with, 'stsz') + 16;
    substr($with, $stsz + 4, 4) = pack 'N', $f->{sizes}[1] + length $text;
    substr($with, index($with, 'mdat') - 4, 4) = pack 'N', $f->{mdat_length} + length $text;
    my @plain = Video::Frames::_decode($path, 1);
    @read = Video::Frames::_decode(written('text.mp4', $with), 1);
    is("@read", "@plain", 'a unit that is no slice, before the slice, is stepped over');
}

# Memory that runs out at each asking.
{
    my $path = path('shuffled.mp4');
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_decode($path, 3);
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $held) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        $wrong++ if (Video::Frames::_decode($path, 3))[0] != 2;
        $held++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    is($wrong, 0, "memory that runs out at each of the $askings askings of a decoded frame is an answer");
    is($held, 0, 'and nothing is left held');
}

done_testing;
