#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames qw(writer reader rgba);

# What a reader, a writer and a player hold to at their edges: how much
# memory a file may ask for, a system call that a signal cut short, keys
# behind an answer that never ends, and the time a frame far on is due.

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }
sub slurp { open my $in, '<:raw', $_[0] or die "$_[0]: $!"; local $/; return scalar <$in> }

sub said {
    my ($code) = @_;
    my $lived = eval { $code->(); 1 };
    my $words = $lived ? 'nothing was refused' : $@;
    $words =~ s/ at \S+ line \d+\.\n\z//;
    return $words;
}

# ---- the index of a file's frames ----------------------------------------------

# A file of one frame, made to say it has `count` frames of one byte each
# in its one chunk, and made as long as that says.
sub claiming {
    my ($name, $count) = @_;
    my $path = path($name);
    my $video = writer($path, width => 16, height => 16, frames => 1);
    $video->frame("\x80\x80\x80\xff" x 256);
    $video->end;
    my $all = slurp($path);
    my %at = map { $_ => index($all, $_) } qw(stsz stsc);
    die 'a box is missing' if grep { $_ < 0 } values %at;
    substr($all, $at{stsz} + 8, 8)  = pack 'N2', 1, $count;
    substr($all, $at{stsc} + 16, 4) = pack 'N', $count;
    open my $out, '>:raw', $path or die $!;
    print {$out} $all;
    close $out or die $!;
    truncate $path, length($all) + $count or die $!;
    return $path;
}

{
    my $path = claiming('many.mp4', 2_000_000);
    my $length = -s $path;
    Video::Frames::_allocator_hook(-1);
    my $words = said(sub { reader($path) });
    my $asked = Video::Frames::_allocator_bytes();
    Video::Frames::_allocator_restore();
    like($words, qr/\Areader: .* is not a video of a kind read here\z/,
        'a file that says it has two million frames of a byte each is no video');
    cmp_ok($asked, '<', $length, "and opening it asked for $asked bytes of memory, which is less than its $length");
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

{
    # The edge itself: twelve bytes of the file for each frame.
    my $one = -s claiming('one.mp4', 0);
    my $most = int($one / 11);
    $most-- while $most > ($one + $most) / 12;
    $most++ while $most + 1 <= int(($one + $most + 1) / 12);
    my $back = eval { reader(claiming('edge.mp4', $most)) };
    ok($back, "a file of $one bytes and $most more says $most frames, and is opened") or diag $@;
    is($back && $back->info->{frames}, $most, 'with that many');
    like(said(sub { reader(claiming('over.mp4', $most + 1)) }), qr/is not a video of a kind read here\z/,
        'and one frame more than it has twelve bytes for is refused');
}

{
    # The shortest frames this module writes, a great many of them.
    my $count = 3000;
    my $path = path('flat.mp4');
    my $video = writer($path, width => 16, height => 16, frames => $count, quality => 1);
    my $frame = "\x80\x80\x80\xff" x 256;
    $video->frame($frame) for 1 .. $count;
    my $about = $video->end;
    cmp_ok($about->{bytes}, '>=', 12 * $count, "a video of $count frames that are all one colour is $about->{bytes} bytes: twelve a frame and more");
    my $back = eval { reader($path) };
    ok($back, 'and it is read') or diag $@;
    is($back && $back->info->{frames}, $count, 'every frame of it');
}
unlink path($_) for @{ held() };

# ---- a system call that a signal cut short --------------------------------------

my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
{
    my @r = Video::Frames::_file(path('whole.mp4'), \@some, width => 32, height => 16);
    is($r[0], 0, 'a file is written');
    my $whole = slurp(path('whole.mp4'));
    Video::Frames::_filing_hook(-1);
    Video::Frames::_file(path('cut.mp4'), \@some, width => 32, height => 16);
    my $calls = Video::Frames::_filing_restore();
    unlink path('cut.mp4');
    my ($written, $refused, $wrong, $left) = (0, 0, 0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EINTR);
        @r = Video::Frames::_file(path('cut.mp4'), \@some, width => 32, height => 16);
        Video::Frames::_filing_restore();
        if ($r[0] == 0) {
            $written++;
            $wrong++ if slurp(path('cut.mp4')) ne $whole;
            unlink path('cut.mp4');
        } else {
            $refused++;
            $wrong++ if $r[0] != 5 || $r[1] != Errno::EINTR;
        }
        $left++ if "@{ held() }" ne 'whole.mp4';
    }
    cmp_ok($written, '>=', 8, "a signal that cuts short each of the $calls system calls of writing in turn: $written of them were writes, and were tried again");
    is($wrong, 0, 'each time the file is the same file, byte for byte');
    cmp_ok($refused, '>=', 1, "the other $refused are not writes, and the file could not be written");
    is($left, 0, 'and the directory holds what it held before');

    Video::Frames::_filing_hook(-1);
    my @whole = Video::Frames::_decode(path('whole.mp4'), 2);
    $calls = Video::Frames::_filing_restore();
    is($whole[0], 0, 'through the seam a frame is read');
    my ($read, $not_read) = (0, 0);
    $wrong = 0;
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EINTR);
        my @got = Video::Frames::_decode(path('whole.mp4'), 2);
        Video::Frames::_filing_restore();
        if ($got[0] == 0) {
            $read++;
            $wrong++ if "@got" ne "@whole";
        } else {
            $not_read++;
            $wrong++ if $got[0] != 4 || $got[1] != Errno::EINTR;
        }
    }
    cmp_ok($read, '>=', 3, "and of the $calls system calls of reading, $read are reads that were asked for again");
    is($wrong, 0, 'each giving the frame it gives with no signal');
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

# ---- keys behind an answer that never ends ---------------------------------------

{
    my $room = 256;
    my $string = "\033]" . 'x' x ($room - 2);
    is_deeply([ Video::Frames::_keys($string) ], [''],
        'an answer that fills all that is held and has not ended is let go, so that keys can come');
    is_deeply([ Video::Frames::_keys(substr $string, 0, $room - 1) ], [ substr $string, 0, $room - 1 ],
        'one byte short of that it is kept, as any answer still on its way is');
    is_deeply([ Video::Frames::_keys('q' . substr $string, 0, $room - 1) ], [ ord 'q', substr $string, 0, $room - 1 ],
        'a key before it is given, and the room that makes lets it be kept');
    is_deeply([ Video::Frames::_keys("\033[" . '1' x ($room - 2)) ], [''], 'a code of numbers with no end is let go the same way');
    is_deeply([ Video::Frames::_keys("\033[1;2R" . "\033]" . 'x' x ($room - 8)) ], [ "\033]" . 'x' x ($room - 8) ],
        'and behind an answer that did end, one that has not is kept: there is room again');
}

# ---- when a frame is due ---------------------------------------------------------

is_deeply([ Video::Frames::_clock_due(0, 30, 1) ], [ 0, 0 ], 'the first frame is due at once');
is_deeply([ Video::Frames::_clock_due(1, 30, 1) ], [ 0, 33333333 ], 'the second a thirtieth of a second on, rounded down');
is_deeply([ Video::Frames::_clock_due(30, 30, 1) ], [ 1, 0 ], 'the thirty-first a second on');
is_deeply([ Video::Frames::_clock_due(1001, 30000, 1001) ], [ 33, 400033333 ], 'frame 1,001 at 30,000 to 1,001');
is_deeply([ Video::Frames::_clock_due(100_000_000, 30000, 1001) ], [ 3336666, 666666666 ],
    'and frame 100,000,000 at that rate, whose thousand millionths are more than 64 bits hold when multiplied out');
is_deeply([ Video::Frames::_clock_due(4, 2147483647, 2147483647) ], [ 4, 0 ], 'at the largest rate there is, of one frame a second');
like(said(sub { Video::Frames::_clock_due(1, 0, 1) }), qr/\A_clock_due: the rate's upper number is a whole number from 1 to 2147483647\z/, 'a rate of nought is refused');
like(said(sub { Video::Frames::_clock_due(1, 30, 0) }), qr/\A_clock_due: the rate's lower number is a whole number from 1 to 2147483647\z/, 'in either place');
like(said(sub { Video::Frames::_clock_due(-1, 30, 1) }), qr/\A_clock_due: a frame is a whole number from 0\z/, 'and so is a frame before the first');

# ---- planes larger than any video -----------------------------------------------

{
    my ($width, $height) = (4098, 2);
    my $frame = rgba({ width => $width, height => $height, y => "\x80" x ($width * $height),
                       cb => "\x80" x ($width * $height / 4), cr => "\x80" x ($width * $height / 4) });
    is(length $frame, $width * $height * 4, 'planes wider than any video are a frame of four bytes a pixel');
}

done_testing;
