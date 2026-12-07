#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub written { my ($name, $bytes) = @_; open my $out, '>:raw', path($name) or die; print {$out} $bytes; close $out; return path($name) }

# What _index gives, by name.
sub index_of {
    my ($path, @most) = @_;
    my %i;
    @i{qw(code why width height rate_upper rate_lower frames sps pps length_bytes places)} = Video::Frames::_index($path, @most);
    return \%i;
}

# Every file the writer makes is indexed as the second reader indexes it.
for my $case ([ 32, 16, 1 ], [ 64, 48, 5 ], [ 70, 50, 17 ], [ 16, 16, 300 ]) {
    my ($width, $height, $count) = @$case;
    my @names = TestFrames::names();
    my @frames = map { TestFrames::frame($names[ $_ % 4 ], $width, $height) } 0 .. ($count < 17 ? $count : 4) - 1;
    @frames = map { $frames[ $_ % @frames ] } 0 .. $count - 1;
    my $path = path("w$count.mp4");
    Video::Frames::_file($path, \@frames, width => $width, height => $height, rate => [ 24000, 1001 ]);
    my $f = Mp4Reference::read_file($path);
    my $i = index_of($path);
    is_deeply([ @$i{qw(code why width height rate_upper rate_lower frames length_bytes)} ], [ 0, 0, $width, $height, 24000, 1001, $count, 4 ],
              "a file of $count frames of $width by $height: the info is what was asked");
    is_deeply($i->{places}, [ map { ($f->{places}[$_], $f->{sizes}[$_]) } 0 .. $count - 1 ], 'and every frame\'s place and length are those the second reader finds');
    is($i->{sps} . $i->{pps}, $f->{sps} . $f->{pps}, 'with the two parameter sets');
}

# Files made by hand, each from the frames of one the writer made.
my $source = Mp4Reference::read_file(path('w5.mp4'));
my @samples = @{ $source->{frames} };
my @want = map { [ Video::Frames::_decode(path('w5.mp4'), $_) ] } 0 .. 4;

sub box { my ($name, $body) = @_; return pack('N a4', 8 + length $body, $name) . $body }
sub wide_box { my ($name, $body) = @_; return pack('N a4 N N', 1, $name, 0, 16 + length $body) . $body }

# A moov for five frames of 64 by 48, with its tables given.
sub moov {
    my (%t) = @_;
    my $entry = pack('x6 n x16 n n N N x4 n a32 n n', 1, 64, 48, 0x480000, 0x480000, 1, '', 24, 0xFFFF)
              . box('avcC', $t{avcc} // pack('C6 n a* C n a*', 1, 66, 0xC0, 30, 0xFF, 0xE1, length $source->{sps}, $source->{sps}, 1, length $source->{pps}, $source->{pps}));
    my $stbl = box('stsd', pack('N N', 0, 1) . box('avc1', $entry))
             . box('stts', $t{stts} // pack('N N N N', 0, 1, 5, 1001))
             . box('stsc', pack('N N', 0, scalar(@{ $t{runs} }) / 3) . pack('N*', @{ $t{runs} }))
             . box('stsz', pack('N N N', 0, 0, 5) . pack('N*', map { length } @samples))
             . ($t{places} // ($t{wide} ? box('co64', pack('N N', 0, scalar @{ $t{chunks} }) . pack('(N N)*', map { (0, $_) } @{ $t{chunks} }))
                                       : box('stco', pack('N N', 0, scalar @{ $t{chunks} }) . pack('N*', @{ $t{chunks} }))))
             . ($t{more} // '');
    my $video = box('trak', box('tkhd', pack('N x8 N x4 N x52 N N', 3, 1, 5005, 64 << 16, 48 << 16))
              . box('mdia', box('mdhd', $t{mdhd} // pack('N x8 N N n n', 0, 24000, 5005, 0x55C4, 0))
                          . box('hdlr', pack('x8 a4 x12 a*', 'vide', "\0"))
                          . box('minf', box('vmhd', pack('N x8', 1)) . box('stbl', $stbl))));
    my $sound = box('trak', box('tkhd', pack('N x80', 3))
              . box('mdia', box('mdhd', pack('N x8 N N n n', 0, 44100, 0, 0x55C4, 0))
                          . box('hdlr', pack('x8 a4 x12 a*', 'soun', "\0"))
                          . box('minf', box('stbl', box('stsd', pack('N N', 0, 0))))));
    my $inside = box('mvhd', pack('x12 N N x80', 24000, 5005)) . ($t{sound} ? $sound : '') . $video;
    return $t{wide_moov} ? wide_box('moov', $inside) : box('moov', $inside);
}

my $ftyp = box('ftyp', 'isom' . pack('N', 512) . 'isomavc1');
my @made;
{
    # moov last: the frames at once after ftyp and the head of mdat.
    my $at = length($ftyp) + 8;
    push @made, [ 'moov after mdat', $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at]) ];
    # Lengths of 64 bits on moov and on mdat.
    my $moov = moov(runs => [ 1, 5, 1 ], chunks => [0], wide_moov => 1);
    $at = length($ftyp) + length($moov) + 16;
    $moov = moov(runs => [ 1, 5, 1 ], chunks => [$at], wide_moov => 1);
    push @made, [ 'lengths of 64 bits', $ftyp . $moov . wide_box('mdat', join '', @samples) ];
    # Two chunks, of two frames and of three, with other bytes between.
    $at = length($ftyp) + 8;
    my $second = $at + length($samples[0]) + length($samples[1]) + 7;
    push @made, [ 'two chunks', $ftyp . box('mdat', join('', @samples[ 0, 1 ]) . 'between' . join('', @samples[ 2 .. 4 ]))
                               . moov(runs => [ 1, 2, 1, 2, 3, 1 ], chunks => [ $at, $second ]) ];
    # Three chunks, the first two of two frames by one run.
    my $third = $second - 7 + length($samples[2]) + length($samples[3]);
    push @made, [ 'runs of chunks', $ftyp . box('mdat', join('', @samples)) . moov(runs => [ 1, 2, 1, 3, 1, 1 ], chunks => [ $at, $second - 7, $third ]) ];
    # Places of 64 bits.
    push @made, [ 'co64', $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], wide => 1) ];
    # A sound track before the video.
    push @made, [ 'a sound track first', $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], sound => 1) ];
    # A box that runs to the end of the file, and one that is not known.
    my $tail = moov(runs => [ 1, 5, 1 ], chunks => [ $at + 12 ]);
    substr($tail, 0, 4) = pack 'N', 0;
    push @made, [ 'a moov that runs to the end of the file', $ftyp . box('free', 'pad!') . box('mdat', join '', @samples) . $tail ];
    # A box with a length of 64 bits among the tables, which is stepped
    # over, and the head of one at their end with no room for its length,
    # where the walk stops.
    push @made, [ 'a box of 64 bits among the tables', $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], more => wide_box('free', 'pad!')) ];
    push @made, [ 'half the head of a box at the end of the tables', $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], more => pack('N a4', 1, 'free')) ];
    # A media head of the second kind, whose numbers are 64 bits wide.
    push @made, [ 'a media head with times of 64 bits', $ftyp . box('mdat', join '', @samples)
                                                      . moov(runs => [ 1, 5, 1 ], chunks => [$at], mdhd => pack('N x16 N x8 n n', 1 << 24, 24000, 0x55C4, 0)) ];
    # A box of 64 bits at the top of the file, before the frames.
    push @made, [ 'a box of 64 bits before the frames', $ftyp . wide_box('free', 'pad!') . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [ $at + 20 ]) ];
}
for my $case (@made) {
    my ($what, $bytes) = @$case;
    my $path = written('made.mp4', $bytes);
    my $i = index_of($path);
    is_deeply([ @$i{qw(code width height rate_upper rate_lower frames)} ], [ 0, 64, 48, 24000, 1001, 5 ], "$what: indexed");
    my $wrong = 0;
    for my $n (0 .. 4) {
        my @got = Video::Frames::_decode($path, $n);
        $wrong++ if "@got" ne "@{ $want[$n] }";
    }
    is($wrong, 0, 'and every frame decodes as it does from the file the writer made');
}

# What is refused, each with the answer that it is not a video of a kind
# read here.
{
    my $at = length($ftyp) + 8;
    my $good = $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at]);
    my %refused = (
        'no video track' => sub { (my $b = $good) =~ s/vide/soun/; $b },
        'a sample entry that is not avc1' => sub { (my $b = $good) =~ s/avc1(?=\0{6})/hvc1/; $b },
        'a ctts box' => sub { (my $b = $good) =~ s/stts/ctts/; $b },
        'no stsz box' => sub { (my $b = $good) =~ s/stsz/stzz/; $b },
        'a frame that lies outside the file' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [ length($good) - 10 ]) },
        'a chunk placed past the end' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [4000000000]) },
        'fewer frames in its chunks than it counts' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 4, 1 ], chunks => [$at]) },
        'runs of chunks that do not begin at the first' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 2, 5, 1 ], chunks => [$at]) },
        'a box of two bytes' => sub { $ftyp . pack('N a4', 2, 'free') . $good },
        'a box longer than the file' => sub { $ftyp . pack('N a4', 90000, 'free') . $good },
        'no moov at all' => sub { $ftyp . box('mdat', join '', @samples) },
        'a moov inside another box' => sub { $ftyp . box('mdat', join '', @samples) . box('wrap', moov(runs => [ 1, 5, 1 ], chunks => [$at])) },
        'nothing' => sub { '' },
        'a media head too short to hold its rate' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], mdhd => pack('N x8', 0)) },
        'a media head of 64 bits too short to hold its rate' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], mdhd => pack('N x16', 1 << 24)) },
        'a second set promised and not there' => sub {
            $ftyp . box('mdat', join '', @samples)
                  . moov(runs => [ 1, 5, 1 ], chunks => [$at], avcc => pack('C6 n a*', 1, 66, 0xC0, 30, 0xFF, 0xE2, length $source->{sps}, $source->{sps}));
        },
        'a second set longer than what is left' => sub {
            $ftyp . box('mdat', join '', @samples)
                  . moov(runs => [ 1, 5, 1 ], chunks => [$at], avcc => pack('C6 n a* n', 1, 66, 0xC0, 30, 0xFF, 0xE2, length $source->{sps}, $source->{sps}, 900));
        },
        'a rate of nought' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], stts => pack('N N N N', 0, 1, 5, 0)) },
        'a clock that does not tick' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], mdhd => pack('N x8 N N n n', 0, 0, 5005, 0x55C4, 0)) },
        'frames shown in another order than they are stored' => sub {
            $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], more => box('ctts', pack('N N N N', 0, 1, 5, 0)));
        },
        'a table of places too short to count them' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 5, 1 ], chunks => [$at], places => box('stco', pack('N', 0))) },
        'runs of chunks that do not go forward' => sub { $ftyp . box('mdat', join '', @samples) . moov(runs => [ 1, 2, 1, 1, 3, 1 ], chunks => [ $at, $at + 9 ]) },
        'a moov with nothing in it' => sub { $ftyp . box('mdat', join '', @samples) . box('moov', '') },
        'the head of a box of 64 bits with no room for its length' => sub { $ftyp . pack('N a4', 1, 'free') . 'abc' },
        'seven bytes' => sub { 'abcdefg' },
    );
    for my $what (sort keys %refused) {
        my $i = index_of(written('bad.mp4', $refused{$what}->()));
        is($i->{code}, 3, "$what is refused");
    }
    my $i = index_of(written('good.mp4', $good), 64 * 48 - 1);
    is($i->{code}, 3, 'more pixels than the caller will hold are refused');
    is(index_of(path('good.mp4'), 64 * 48)->{code}, 0, 'and exactly as many are not');
}

# A count of 4,000,000,000 frames in a small file is refused before any
# memory is asked for it.
{
    my $bytes = Mp4Reference::slurp(path('w5.mp4'));
    my $stsz = index($bytes, 'stsz');
    for my $case ([ 'with a length for each', pack('N N N', 0, 0, 4000000000) ], [ 'all of one length', pack('N N N', 0, 1, 4000000000) ]) {
        my ($what, $head) = @$case;
        (my $bad = $bytes) =~ s/\A(.{$stsz}stsz).{12}/$1$head/s;
        my $path = written('many.mp4', $bad);
        Video::Frames::_allocator_hook(-1);
        my $i = index_of($path);
        my $asked = Video::Frames::_allocator_bytes();
        Video::Frames::_allocator_restore();
        is($i->{code}, 3, "a count of 4,000,000,000 frames $what, in a file of " . length($bad) . ' bytes, is refused');
        cmp_ok($asked, '<', 2 * length $bad, "with $asked bytes of memory asked for, which is less than twice the file");
    }
}

# A file cut at every length from nothing to the end of its moov, and each
# byte of its moov set to 0, to 255 and to its value plus 1: an answer
# every time, and where the answer is a reader, every frame inside the file.
{
    my $bytes = Mp4Reference::slurp(path('w5.mp4'));
    my $f = Mp4Reference::read_file(path('w5.mp4'));
    my ($answers, $outside, $opened) = (0, 0, 0);
    for my $length (0 .. $f->{moov_ends}) {
        my $i = index_of(written('cut.mp4', substr $bytes, 0, $length));
        $answers++ if defined $i->{code};
        $opened++ if $i->{code} == 0;
    }
    is($answers, $f->{moov_ends} + 1, "a file cut at each of $answers lengths is answered every time");
    is($opened, 0, 'and never opened, since its frames lie past where it was cut');
    my $tried = 0;
    ($answers, $opened) = (0, 0);
    for my $at (32 .. $f->{moov_ends} - 1) {
        my $was = ord substr $bytes, $at, 1;
        for my $to (0, 255, ($was + 1) % 256) {
            next if $to == $was;
            my $changed = $bytes;
            substr($changed, $at, 1) = chr $to;
            my $i = index_of(written('changed.mp4', $changed));
            $tried++;
            $answers++ if defined $i->{code};
            next if $i->{code};
            $opened++;
            my @places = @{ $i->{places} };
            while (my ($place, $size) = splice @places, 0, 2) {
                $outside++ if $place + $size > length $changed;
            }
            # And every frame of it can be asked for.
            Video::Frames::_decode(path('changed.mp4'), $_) for 0 .. ($i->{frames} > 6 ? 5 : $i->{frames} - 1);
        }
    }
    is($answers, $tried, "a moov with one byte changed, $tried ways, is answered every time");
    is($outside, 0, "and of the $opened that were opened not one frame lies outside the file");
}

# Memory that runs out at each asking.
{
    Video::Frames::_allocator_hook(-1);
    index_of(path('w5.mp4'));
    my $askings = Video::Frames::_allocator_calls();
    my ($wrong, $held) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        $wrong++ if index_of(path('w5.mp4'))->{code} != 2;
        $held++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    is($wrong, 0, "memory that runs out at each of the $askings askings of an index is an answer");
    is($held, 0, 'and nothing is left held');
}

# What is no file to read.
{
    my $i = index_of($dir);
    is($i->{code}, 4, 'a directory could not be read');
    ok($i->{why} == Errno::EISDIR || $i->{why} == Errno::EACCES || $i->{why} == Errno::EINVAL, 'for the system\'s reason');
    $i = index_of(path('nothing-here.mp4'));
    is_deeply([ @$i{qw(code why)} ], [ 4, Errno::ENOENT ], 'a file that is not there could not be read, and the system says why');
    # The system calls of reading, each failing in turn: of the file the
    # writer made, and of one with a box of 64 bits at its top.
    my ($wide) = grep { $_->[0] eq 'a box of 64 bits before the frames' } @made;
    for my $file (path('w5.mp4'), written('wide-top.mp4', $wide->[1])) {
        Video::Frames::_filing_hook(-1);
        Video::Frames::_decode($file, 2);
        my $calls = Video::Frames::_filing_restore();
        my $wrong = 0;
        for my $n (0 .. $calls - 1) {
            Video::Frames::_filing_hook($n, Errno::EIO);
            my @got = Video::Frames::_decode($file, 2);
            Video::Frames::_filing_restore();
            $wrong++ if $got[0] != 4 || $got[1] != Errno::EIO;
        }
        is($wrong, 0, "a file that fails at each of the $calls system calls of reading it could not be read, for the system's reason");
    }
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

done_testing;
