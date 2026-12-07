#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'kaleidoscopes.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub bytes_of { open my $fh, '<:raw', $_[0] or die "cannot read $_[0]: $!"; local $/; my $all = <$fh>; close $fh; $all }
sub written  { open my $fh, '>:raw', $_[0] or die "cannot write $_[0]: $!"; print {$fh} $_[1]; close $fh or die $! }

# Check two. The file says what was asked, every frame the decoder reads
# is exactly what the encoder said a decoder would give for the frame
# drawn again, and each is near the frame drawn.
my $k = TestKaleidoscopes::made();
$k->write(path('loop.mp4'));
{
    my $read = $k->decodes(path('loop.mp4'));
    is_deeply([ sort keys %$read ], [ qw(bound exact first frames largest ok said) ], 'check two says seven things');
    ok($read->{ok}, 'check two passes on a video the kaleidoscope wrote');
    ok($read->{said}, 'the file says the size, the rate and the frames that were asked for');
    is($read->{frames}, 30, '30 frames were compared');
    is($read->{exact}, 30, 'all 30 are exactly what the encoder said a decoder would give');
    is($read->{first}, undef, 'and none is the first to fail');
    is($read->{bound}, 4500, 'at quality 70 the bound is a mean squared difference of 45');
    cmp_ok($read->{largest}, '>', 0, "the largest difference of a frame from the frame drawn is $read->{largest} hundredths");
    cmp_ok($read->{largest}, '<=', $read->{bound}, 'which is inside the bound');
}

# For each arrangement, at three qualities.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    for my $quality (1, 40, 100) {
        my $made = TestKaleidoscopes::made(mirrors => $mirrors, quality => $quality, rate => 10, colours => (TestKaleidoscopes::lists())[1]);
        $made->write(path('made.mp4'));
        my $read = $made->decodes(path('made.mp4'));
        ok($read->{ok} && $read->{exact} == 10, "$name at quality $quality: check two passes ($read->{largest} of $read->{bound})");
    }
}

# The bound falls as the quality rises, and is what was measured with
# room above it.
{
    my @bounds = map { my $q = $_; TestKaleidoscopes::made(quality => $q, size => 16)->decodes(path('loop.mp4'))->{bound} } 1 .. 100;
    is_deeply([ @bounds[ 0, 24, 49, 69, 99 ] ], [ 750000, 120000, 16000, 4500, 400 ], 'the bound at qualities 1, 25, 50, 70 and 100');
    is(scalar(grep { $bounds[$_] > $bounds[ $_ - 1 ] } 1 .. 99), 0, 'and it never rises as the quality does');
}

# It fails, and says which frame, on a file that is not this video.
{
    # Another seed.
    my $other = TestKaleidoscopes::made(seed => 'amber');
    $other->write(path('amber.mp4'));
    my $read = $k->decodes(path('amber.mp4'));
    ok(!$read->{ok}, 'check two fails on the video of another seed');
    ok($read->{said}, 'which says the same size, rate and frames');
    is($read->{first}, 0, 'and fails at its first frame');
    is($read->{exact}, 0, 'with no frame exact');
    is($read->{frames}, 30, 'of the 30 compared');

    # Another quality: every frame is near, and none is exact.
    my $soft = TestKaleidoscopes::made(quality => 60);
    $soft->write(path('soft.mp4'));
    $read = $k->decodes(path('soft.mp4'));
    ok(!$read->{ok}, 'it fails on the same video written at another quality');
    is_deeply([ $read->{first}, $read->{exact} ], [ 0, 0 ], 'at its first frame, with none exact');
    cmp_ok($read->{largest}, '<=', $soft->decodes(path('soft.mp4'))->{bound}, 'though every frame is near the frame drawn');
    ok($soft->decodes(path('soft.mp4'))->{ok}, 'and the kaleidoscope that wrote it passes it');

    # Fewer frames.
    my $short = TestKaleidoscopes::made(rate => 29);
    $short->write(path('short.mp4'));
    $read = $k->decodes(path('short.mp4'));
    ok(!$read->{ok} && !$read->{said}, 'it fails on a video with fewer frames, which does not say what was asked');
    is_deeply([ $read->{first}, $read->{frames} ], [ 0, 0 ], 'before any frame is compared');

    # Another size.
    my $small = TestKaleidoscopes::made(size => 32);
    $small->write(path('small.mp4'));
    $read = $k->decodes(path('small.mp4'));
    ok(!$read->{ok} && !$read->{said}, 'and on a video of another size');

    # The same frames at another rate.
    my $rate = TestKaleidoscopes::made(rate => [ 60, 2 ]);
    $rate->write(path('rate.mp4'));
    $read = $k->decodes(path('rate.mp4'));
    ok($read->{ok}, 'a video of 60 frames in 2 seconds is the video of 30 in 1, and passes');

    # One frame of the file changed. The frames lie one after another at
    # the end of the file, and the reader says where each is by reading
    # it: the frame is found here by its coded bytes.
    my $whole = bytes_of(path('loop.mp4'));
    for my $frame (0, 17, 29) {
        # The bytes of a frame differ from those of every other, so the
        # place where a file with that frame redrawn first differs from
        # this one is inside it. A byte near the end of the file is in
        # the last frame, and the first after the tables is in the first.
        my $at = $frame == 29 ? length($whole) - 9 : $frame == 0 ? index($whole, 'mdat') + 40 : int((index($whole, 'mdat') + 40) + (length($whole) - index($whole, 'mdat') - 40) * ($frame + 0.5) / 30);
        my $changed = $whole;
        substr($changed, $at, 1) = chr(ord(substr $changed, $at, 1) ^ 0x10);
        written(path('changed.mp4'), $changed);
        $read = $k->decodes(path('changed.mp4'));
        ok(!$read->{ok}, "it fails on the video with one bit changed at byte $at");
        cmp_ok(abs($read->{first} - $frame), '<=', 1, "and says frame $read->{first} is the first that fails, which is where that byte is");
        cmp_ok($read->{exact}, '>=', 28, "with $read->{exact} of the 30 exact");
    }
}

# Two frames of the file that no decoder can read, each with the length
# written before it made a length it has not got: the first of them is
# the one named, and the rest are still compared. Where each frame lies
# is read from the file's own tables.
{
    my $whole = bytes_of(path('loop.mp4'));
    my $sizes_at = index($whole, 'stsz') + 16;
    my @sizes = unpack 'N30', substr $whole, $sizes_at, 120;
    my $place = unpack 'N', substr $whole, index($whole, 'stco') + 12, 4;
    my $changed = $whole;
    for my $frame (0 .. 29) {
        substr($changed, $place, 4) = pack 'N', 0xFFFFFFF0 if $frame == 5 || $frame == 20;
        $place += $sizes[$frame];
    }
    is($place, length $whole, 'the frames of a file lie one after another to its end');
    written(path('twice.mp4'), $changed);
    my $read = $k->decodes(path('twice.mp4'));
    ok(!$read->{ok}, 'it fails on the video with two frames that cannot be read');
    is($read->{first}, 5, 'and says the first of the two');
    is($read->{frames}, 30, 'having gone on to the end');
    is($read->{exact}, 28, 'with the other 28 exact');
}

# What cannot be read at all is said in words.
{
    my $lived = eval { $k->decodes(path('none.mp4')); 1 };
    like($@, qr/\Adecodes: .*none\.mp4 could not be read: \S/, 'a file that is not there could not be read');
    written(path('words.mp4'), 'these are words and no video' x 20);
    $lived = eval { $k->decodes(path('words.mp4')); 1 };
    like($@, qr/\Adecodes: .*words\.mp4 is not a video of a kind read here at /, 'and a file of words is not a video');
    written(path('cut.mp4'), substr bytes_of(path('loop.mp4')), 0, 2000);
    my $read = eval { $k->decodes(path('cut.mp4')) };
    ok(!$read || !$read->{ok}, 'a video cut short does not pass');
    ok($k->decodes(path('loop.mp4'))->{ok}, 'and after all of that the whole one still does');
}

# Called after every frame, and stopped by it.
{
    my @called;
    my $read = $k->decodes(path('loop.mp4'), each => sub { push @called, "@_"; 1 });
    is_deeply(\@called, [ map { "$_ 30" } 1 .. 30 ], 'each is called after every frame that is compared');
    ok($read->{ok}, 'and the check passes as it does without it');
    @called = ();
    is($k->decodes(path('loop.mp4'), each => sub { push @called, $_[0]; $_[0] < 5 }), undef, 'each answering false stops the check, which answers undef');
    is(scalar @called, 5, 'after five frames');
    ok(!eval { $k->decodes(path('loop.mp4'), each => sub { die "stop\n" }); 1 }, 'each dying stops it');
    is($@, "stop\n", 'with its own words');
    ok(-s path('loop.mp4'), 'and the file is still there');
}

done_testing;
