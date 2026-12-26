#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer reader coded);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

my $frame = TestFrames::frame('discs', 32, 16);
my %size = (width => 32, height => 16);

# A writer that goes out of scope before its end leaves no file.
{
    {
        my $video = writer(path('gone.mp4'), %size, frames => 3);
        $video->frame($frame);
        is_deeply(held(), ['gone.mp4.writing'], 'while it is written a video is beside its path, as PATH.writing');
    }
    is_deeply(held(), [], 'a writer that goes out of scope leaves no file and no .writing file');
    is(Video::Frames::_allocator_live(), 0, 'and holds nothing');
}

# abandon does the same on purpose, and the writer is then ended.
{
    my $video = writer(path('left.mp4'), %size, frames => 2);
    $video->frame($frame);
    is($video->abandon, undef, 'abandon gives nothing back');
    is_deeply(held(), [], 'and leaves no file');
    ok(!eval { $video->frame($frame); 1 }, 'a frame on an abandoned writer croaks');
    ok(!eval { $video->end; 1 }, 'and so does its end');
    is(eval { $video->abandon; 'again' }, 'again', 'abandoning it again is nothing');
}

# An end before the count removes what was written.
{
    my $video = writer(path('short.mp4'), %size, frames => 3);
    $video->frame($frame) for 1, 2;
    ok(!eval { $video->end; 1 }, 'an end before the count croaks');
    is_deeply(held(), [], 'and no file is left');
}

# What was at the path stays there until the new video is whole.
{
    open my $out, '>', path('kept.mp4') or die;
    print {$out} 'the old one';
    close $out;
    my $video = writer(path('kept.mp4'), %size, frames => 1);
    is(-s path('kept.mp4'), 11, 'what was at the path is there while the new video is written');
    $video->frame($frame);
    $video->end;
    is(reader(path('kept.mp4'))->info->{frames}, 1, 'and is replaced when it is ended');
    unlink path('kept.mp4') or die "cannot remove kept.mp4: $!";
}

# A frame given as a tied scalar is fetched once, and so is every named
# argument.
{
    package Video::Frames::Test::Counted;
    sub TIESCALAR { my ($class, $value) = @_; return bless { value => $value, fetched => 0 }, $class }
    sub FETCH { my ($self) = @_; $self->{fetched}++; return $self->{value} }
}
{
    my %tied;
    my %given = (width => 32, height => 16, frames => 2, rate => 25, quality => 80);
    tie $tied{$_}, 'Video::Frames::Test::Counted', $given{$_} for keys %given;
    tie my $path, 'Video::Frames::Test::Counted', path('tied.mp4');
    tie my $pixels, 'Video::Frames::Test::Counted', $frame;
    my $video = writer($path, map { $_ => $tied{$_} } sort keys %given);
    is(tied($path)->{fetched}, 1, 'a path that is tied is fetched once');
    is_deeply({ map { $_ => tied($tied{$_})->{fetched} } keys %given }, { map { $_ => 1 } keys %given }, 'and so is every named argument');
    $video->frame($pixels);
    is(tied($pixels)->{fetched}, 1, 'a frame that is tied is fetched once');
    $video->frame($frame);
    $video->end;
    my $back = reader(path('tied.mp4'));
    is_deeply($back->info, { width => 32, height => 16, frames => 2, rate => [ 25, 1 ], rotation => 0 }, 'and the video is the one that was asked for');
    is_deeply($back->planes(0), coded($frame, %size, quality => 80), 'at the quality that was asked');
    tie my $number, 'Video::Frames::Test::Counted', 1;
    $back->frame($number);
    is(tied($number)->{fetched}, 1, 'a frame number that is tied is fetched once');
    # A reader keeps its file open, and Windows removes no file that is open.
    undef $back;
    unlink path('tied.mp4') or die "cannot remove tied.mp4: $!";
}

# A frame is read where it is: the same scalar can be handed over again
# and again, and is not changed.
{
    my $mine = $frame;
    my $video = writer(path('same.mp4'), %size, frames => 3);
    $video->frame($mine) for 1 .. 3;
    $video->end;
    is($mine, $frame, 'a frame handed over three times is as it was');
    my $back = reader(path('same.mp4'));
    is($back->frame(0), $back->frame(2), 'and the three frames written from it are one frame');
    undef $back;
    unlink path('same.mp4') or die "cannot remove same.mp4: $!";
}

# A frame that perl holds as characters, none of them above 255, is the
# bytes it stands for.
{
    my $wide = $frame;
    utf8::upgrade($wide);
    my $video = writer(path('wide.mp4'), %size, frames => 1);
    $video->frame($wide);
    $video->end;
    is_deeply(reader(path('wide.mp4'))->planes(0), coded($frame, %size), 'a frame held as characters under 256 is written as its bytes');
    ok(utf8::is_utf8($wide), 'and the caller\'s scalar is left as it was held');
    unlink path('wide.mp4');
}

# Under -T, a tainted frame and a tainted path are read as any other. A perl
# built with no taint support refuses -T or marks nothing under it.
SKIP: {
    skip 'this perl was built with no taint support', 1
        if $Config{ccflags} =~ /NO_TAINT_SUPPORT/ || exists $Config{taint_support} && !$Config{taint_support};
    my $script = path('taint.pl');
    open my $out, '>', $script or die;
    print {$out} <<'PERL';
use strict;
use warnings;
use Video::Frames qw(writer reader);
unless (${^TAINT}) { print "nothing is tainted\n"; exit }
my ($path, $frame_file) = @ARGV;
open my $in, '<:raw', $frame_file or die "cannot read the frame: $!";
my $frame = do { local $/; <$in> };
close $in;
require Scalar::Util;
die "the frame is not tainted\n" unless Scalar::Util::tainted($frame);
die "the path is not tainted\n" unless Scalar::Util::tainted($path);
my $video = writer($path, width => 32, height => 16, frames => 2);
$video->frame($frame) for 1, 2;
my $about = $video->end;
# A tainted path and a tainted frame that perl holds as characters, and a
# tainted number, are each read from a copy that the mark is taken off.
my ($wide_path, $wide_frame, $width) = ("$path.2", $frame, substr($path, 0, 0) . '32');
utf8::upgrade($wide_path);
utf8::upgrade($wide_frame);
die "the width is not tainted\n" unless Scalar::Util::tainted($width);
my $second = writer($wide_path, width => $width, height => 16, frames => 1);
$second->frame($wide_frame);
my ($clean) = "$path.2" =~ /\A(.*)\z/s;
die "the copy was not written\n" unless $second->end->{frames} == 1 && -s $clean;
unlink $clean;
my $back = reader($path);
print $about->{frames}, ' ', $back->info->{frames}, ' ', length($back->frame(1)), "\n";
PERL
    close $out;
    open $out, '>:raw', path('frame.rgba') or die;
    print {$out} $frame;
    close $out;
    my @inc = map { "-I$_" } grep { !ref } @INC;
    my $said = do {
        local $ENV{PATH} = '';
        delete local @ENV{qw(IFS CDPATH ENV BASH_ENV)};
        my ($perl) = $^X =~ /\A(.*)\z/s;
        open my $from, '-|', $perl, '-T', @inc, $script, path('tainted.mp4'), path('frame.rgba') or die "cannot run perl: $!";
        local $/;
        <$from>;
    };
    unlink path($_) for 'taint.pl', 'frame.rgba', 'tainted.mp4';
    skip 'this perl marks nothing as tainted under -T', 1 if $said eq "nothing is tainted\n";
    is($said, "2 2 2048\n", 'under -T a tainted frame and a tainted path are read as any other');
}

# Two writers at once, each its own video.
{
    my $one = writer(path('one.mp4'), %size, frames => 2, quality => 100);
    my $two = writer(path('two.mp4'), %size, frames => 2, quality => 1);
    for (1, 2) {
        $one->frame($frame);
        $two->frame($frame);
    }
    my ($first, $second) = ($one->end, $two->end);
    cmp_ok($first->{bytes}, '>', $second->{bytes}, 'two writers at once each write their own video');
    is_deeply(held(), [ 'one.mp4', 'two.mp4' ], 'and leave nothing else behind');
}

done_testing;
