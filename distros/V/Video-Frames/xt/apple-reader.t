#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames;

# A decoder from outside: the reader of macOS, through a small Swift tool
# that needs nothing installed. What it gives for every frame of a file
# this dist wrote is held to what the encoder says a decoder will give, to
# the byte. It never saw this code.
#
# And the other way about: files that the encoder of macOS writes are read
# by this dist's decoder, and held to what the decoder of macOS gives.

plan skip_all => 'this is for macOS, whose reader it asks' unless $^O eq 'darwin';
plan skip_all => 'run from the dist\'s own directory, with its tools' unless -f 'tools/apple-frames.swift' && -f 't/frames.pl';
chomp(my $swiftc = `which swiftc 2>/dev/null`);
plan skip_all => 'there is no swiftc here' unless $swiftc;

require './t/frames.pl';

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub slurp { my ($p) = @_; open my $in, '<:raw', $p or die "cannot read $p: $!"; local $/; return scalar <$in> }

for my $tool (qw(apple-frames apple-encode)) {
    my $log = `"$swiftc" -O -o "$dir/$tool" tools/$tool.swift 2>&1`;
    is($?, 0, "tools/$tool.swift compiles") or BAIL_OUT($log);
}

# What Apple's reader gives for a file: its line of size, count and rate,
# and the planes of every frame.
sub apple_reads {
    my ($file, @frames) = @_;
    my $said = `"$dir/apple-frames" "$file" "$dir/out.yuv" @frames 2>/dev/null`;
    return ($said, $? == 0 ? slurp("$dir/out.yuv") : '');
}

my @names = TestFrames::names();

# Every test frame at four qualities and four sizes, and as plain samples.
for my $case ([ 16, 16, quality => 1 ], [ 16, 16, quality => 100 ], [ 64, 64, quality => 1 ], [ 64, 64, quality => 40 ], [ 64, 64 ],
              [ 64, 64, quality => 100 ], [ 304, 304, quality => 40 ], [ 304, 304 ], [ 304, 304, quality => 100 ],
              [ 70, 50, rate => [ 30000, 1001 ] ], [ 64, 64, plain => 1 ], [ 64, 64, unfiltered => 1 ]) {
    my ($width, $height, @how) = @$case;
    my @frames = map { TestFrames::frame($_, $width, $height) } @names;
    my $file = path('ours.mp4');
    my @wrote = Video::Frames::_file($file, \@frames, width => $width, height => $height, @how);
    my ($said, $planes) = apple_reads($file);
    my ($upper, $lower) = @how && $how[0] eq 'rate' ? @{ $how[1] } : (30, 1);
    is($said, "$width $height " . scalar(@frames) . " $upper $lower\n", "$width by $height (@how): Apple's reader says its size, its count and its rate");
    my ($wrong, $size) = (0, $width * $height * 3 / 2);
    for my $n (0 .. $#frames) {
        my @coded = Video::Frames::_coded($frames[$n], width => $width, height => $height, @how);
        $wrong++ if substr($planes, $n * $size, $size) ne join '', @coded[ 0 .. 2 ];
    }
    is($wrong, 0, 'and gives back exactly the planes the encoder rebuilt, for every frame');
}

# 1080: coded as 1088, and every reader must show 1080.
{
    my @frames = map { TestFrames::frame($_, 1080, 1080) } qw(blend discs noise-8);
    my $file = path('big.mp4');
    my @wrote = Video::Frames::_file($file, \@frames, width => 1080, height => 1080);
    my ($said, $planes) = apple_reads($file);
    is($said, "1080 1080 3 30 1\n", 'a video of 1080 a side is said to be 1080 by 1080, and not 1088');
    is($wrote[4], 32, 'at level 3.2');
    my ($wrong, $size) = (0, 1080 * 1080 * 3 / 2);
    for my $n (0 .. 2) {
        my @coded = Video::Frames::_coded($frames[$n], width => 1080, height => 1080);
        $wrong++ if substr($planes, $n * $size, $size) ne join '', @coded[ 0 .. 2 ];
    }
    is($wrong, 0, 'and its frames are exactly the planes the encoder rebuilt');
    like(`avmediainfo "$file" 2>&1`, qr/Dimensions: 1080 x 1080.*Movie analyzed with 0 error/s, 'avmediainfo finds no error in it') if -x '/usr/bin/avmediainfo';
    if (-x '/usr/bin/qlmanage') {
        `qlmanage -t -s 128 -o "$dir" "$file" 2>&1`;
        ok(-s "$file.png", 'and qlmanage makes a thumbnail of it, as Finder will');
    }
}

# The index is at the front: a copy cut off part way through its frames is
# opened, and the frames that are whole are given.
{
    my @frames = map { TestFrames::frame($_, 64, 64) } @names;
    my $file = path('whole.mp4');
    Video::Frames::_file($file, \@frames, width => 64, height => 64);
    my @index = Video::Frames::_index($file);
    my @places = @{ $index[10] };
    # Cut in the middle of the tenth frame.
    my $cut = $places[18] + int($places[19] / 2);
    open my $out, '>:raw', path('cut.mp4') or die;
    print {$out} substr slurp($file), 0, $cut;
    close $out;
    # Asked for every frame of it, the reader of macOS gives none: it holds
    # every frame the index names to the file before it reads one. Asked
    # for the nine that are whole, it gives them.
    my ($said, $planes) = apple_reads(path('cut.mp4'), 9);
    my ($width, $height, $count) = split ' ', $said;
    my $size = 64 * 64 * 3 / 2;
    is($count, 9, 'a copy cut off in its tenth frame is opened, and the nine frames before it are given');
    my $wrong = 0;
    for my $n (0 .. 8) {
        my @coded = Video::Frames::_coded($frames[$n], width => 64, height => 64);
        $wrong++ if substr($planes, $n * $size, $size) ne join '', @coded[ 0 .. 2 ];
    }
    is($wrong, 0, 'the nine that are whole, exactly');
}

# The other way: what Apple's encoder writes, this dist's decoder reads as
# Apple's own decoder does.
for my $case ([ 64, 48, 60000 ], [ 70, 50, 300000 ], [ 304, 304, 2000000 ], [ 640, 360, 6000000 ]) {
    my ($width, $height, $rate) = @$case;
    my @some = grep { !/^flat-(?:black|white)/ } @names;
    @some = @some[ 0 .. 5 ] if $width > 400;
    open my $out, '>:raw', path('in.yuv') or die;
    print {$out} join '', Video::Frames::_planes(TestFrames::frame($_, $width, $height), $width, $height) for @some;
    close $out;
    my $file = path('theirs.mp4');
    my $made = `"$dir/apple-encode" "$dir/in.yuv" $width $height ${\ scalar @some} $rate "$file" 2>&1`;
    is($made, "$width $height " . scalar(@some) . "\n", "Apple's encoder writes a video of $width by $height") or next;
    my ($said, $planes) = apple_reads($file);
    my @index = Video::Frames::_index($file);
    is("@index[ 0, 2, 3, 6 ]", "0 $width $height " . scalar(@some), 'which this dist\'s reader indexes');
    my ($wrong, $size) = (0, $width * $height * 3 / 2);
    for my $n (0 .. $#some) {
        my @read = Video::Frames::_decode($file, $n);
        $wrong++ if $read[0] != 0 || join('', @read[ 2 .. 4 ]) ne substr $planes, $n * $size, $size;
    }
    is($wrong, 0, 'and whose every frame this dist\'s decoder reads to exactly the planes Apple\'s decoder gives');
}

# The files kept in t/data/outside are still what Apple's decoder says.
{
    open my $list, '<', 't/data/outside/manifest.txt' or die;
    my %kept;
    while (<$list>) {
        $kept{$1}[$2] = $3 if /^(\S+) (\d+) ([0-9a-f]{64})$/;
    }
    require Digest::SHA;
    for my $file (sort keys %kept) {
        my ($width, $height) = $file =~ /(\d+)x(\d+)/;
        my ($said, $planes) = apple_reads("t/data/outside/$file");
        my $size = $width * $height * 3 / 2;
        is_deeply([ map { Digest::SHA::sha256_hex(substr $planes, $_ * $size, $size) } 0 .. $#{ $kept{$file} } ], $kept{$file},
                  "$file: the digests kept with it are of what Apple's decoder gives today");
    }
}

done_testing;
