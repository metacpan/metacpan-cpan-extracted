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
require(File::Spec->catfile($here, $_)) for qw(kaleidoscopes.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub left { opendir my $d, $dir or die $!; my @left = sort grep { !/^\.\.?$/ } readdir $d; closedir $d; @left }

# A video of 30 frames at 64 a side.
{
    my $k = TestKaleidoscopes::made();
    my $about = $k->write(path('loop.mp4'));
    is_deeply([ sort keys %$about ], [ qw(bytes frames level path) ], 'writing says the path, the frames, the bytes and the level');
    is($about->{frames}, 30, '30 frames were written');
    is($about->{bytes}, -s path('loop.mp4'), 'the bytes it says are the bytes of the file');
    is($about->{path}, path('loop.mp4'), 'at the path given');
    cmp_ok($about->{level}, '<=', 13, "and so small a video is of a low level ($about->{level})");

    # What Video::Frames' own reader says of it.
    my $video = Video::Frames::reader(path('loop.mp4'));
    my $info = $video->info;
    is_deeply([ @$info{qw(width height frames)} ], [ 64, 64, 30 ], 'the reader of Video::Frames says 64 by 64 and 30 frames');
    is_deeply($info->{rate}, [ 30, 1 ], 'at 30 frames a second');
    # A frame read back is what the encoder says a viewer will see, and
    # that is near the frame that was drawn. Most of the difference is the
    # colour being kept at half the size, which is the same with no video
    # at all.
    my ($read, $drawn) = ($video->frame(12), $k->frame(12));
    is(length $read, length $drawn, 'a frame read back is as large as the frame drawn');
    is($read, Video::Frames::rgba(Video::Frames::coded($drawn, width => 64, height => 64, quality => 70)),
        'and is the frame the encoder says a viewer will see');
    my $apart = sub {
        my ($sum, @a, @b) = (0);
        @a = unpack 'C*', $_[0];
        @b = unpack 'C*', $_[1];
        $sum += ($a[$_] - $b[$_]) ** 2 for 0 .. $#a;
        return $sum / @a;
    };
    my $plain = $apart->($drawn, Video::Frames::rgba(Video::Frames::planes($drawn, width => 64, height => 64)));
    my $coded = $apart->($drawn, $read);
    cmp_ok($coded, '<', $plain + 40, sprintf 'which is near the frame drawn: %.1f apart, where the planes alone are %.1f', $coded, $plain);
    isnt($video->frame(13), $read, 'the next frame read back is another picture');
}

# A rate that is a fraction, and a length of several seconds.
{
    my $k = TestKaleidoscopes::made(rate => [ 30000, 1001 ], seconds => 2, size => 32);
    is($k->about->{frames}, 59, 'two seconds at 30000 / 1001 a second are 59 frames');
    my $about = $k->write(path('ntsc.mp4'));
    is($about->{frames}, 59, 'and 59 are written');
    is_deeply(Video::Frames::reader(path('ntsc.mp4'))->info->{rate}, [ 30000, 1001 ], 'and the file says the rate as it was given');
    ok($k->decodes(path('ntsc.mp4'))->{ok}, 'and the decoder gives each of them back');
}

# Called after every frame.
{
    my $k = TestKaleidoscopes::made();
    my @called;
    my $about = $k->write(path('each.mp4'), each => sub { push @called, "@_"; 1 });
    is_deeply(\@called, [ map { "$_ 30" } 1 .. 30 ], 'each is called after every frame with how many are done and how many there are');
    is(WrittenFiles::digest_of(path('each.mp4')), WrittenFiles::digest_of(path('loop.mp4')), 'and the file is the file written without it');

    # An answer that is not true stops the work, and nothing is left.
    my $before = join ' ', left();
    @called = ();
    my $stopped = $k->write(path('stopped.mp4'), each => sub { push @called, $_[0]; $_[0] < 10 });
    is($stopped, undef, 'each answering false at frame 10 stops the writing, which answers undef');
    is(scalar @called, 10, 'after ten frames');
    is(join(' ', left()), $before, 'and nothing is left at the path or beside it');

    # A callback that dies: its words come through, and nothing is left.
    my $lived = eval { $k->write(path('died.mp4'), each => sub { die "enough\n" if $_[0] == 4; 1 }); 1 };
    ok(!$lived, 'each dying stops the writing');
    is($@, "enough\n", 'with its own words');
    is(join(' ', left()), $before, 'and nothing is left then either');
    my $object = eval { $k->write(path('died.mp4'), each => sub { die { why => 'an object' } }); 1 } ? undef : $@;
    is_deeply($object, { why => 'an object' }, 'and what it died with may be an object');
    ok($k->write(path('after.mp4')), 'the kaleidoscope writes again after all of that');
    is(WrittenFiles::digest_of(path('after.mp4')), WrittenFiles::digest_of(path('loop.mp4')), 'the same file');

    # A callback that makes and frees things, and writes another video.
    my $inner = TestKaleidoscopes::made(seed => 'amber');
    my $nested = $k->write(path('outer.mp4'), each => sub {
        $inner->write(path('inner.mp4')) if $_[0] == 3;
        my @junk = map { [ 1 .. 50 ] } 1 .. 50;
        1;
    });
    is(WrittenFiles::digest_of(path('outer.mp4')), WrittenFiles::digest_of(path('loop.mp4')), 'a video is written whole while its callback writes another');
    ok($inner->decodes(path('inner.mp4'))->{ok}, 'and the other is whole as well');
}

# Written twice in one process, the second time with the test allocators
# of both dists handing out memory full of a pattern: the same bytes.
{
    my %how = (seed => 'glass', colours => (TestKaleidoscopes::lists())[1], mirrors => [ 4, 0, 14, 2, 5, 1, 1, 0, 1 ]);
    TestKaleidoscopes::made(%how)->write(path('plain.mp4'));
    for my $pattern (0xA5, 0x00, 0xFF) {
        Video::Kaleidoscope::_allocator_hook(-1, $pattern);
        Video::Frames::_allocator_hook(-1, $pattern);
        TestKaleidoscopes::made(%how)->write(path('pattern.mp4'));
        my @live = (Video::Kaleidoscope::_allocator_live(), Video::Frames::_allocator_live());
        Video::Kaleidoscope::_allocator_restore();
        Video::Frames::_allocator_restore();
        is(WrittenFiles::digest_of(path('pattern.mp4')), WrittenFiles::digest_of(path('plain.mp4')),
            sprintf 'a video written with all memory full of %02x is the same bytes', $pattern);
        is_deeply(\@live, [ 0, 0 ], 'and nothing of either dist is still held');
    }
}

# Fixed memory: the bytes asked of both dists' allocators do not grow
# with the length of the video beyond what the file's own tables take.
{
    my %asked;
    for my $seconds (1, 10) {
        Video::Kaleidoscope::_allocator_hook(-1);
        Video::Frames::_allocator_hook(-1);
        TestKaleidoscopes::made(seconds => $seconds)->write(path('length.mp4'));
        $asked{$seconds} = [ Video::Kaleidoscope::_allocator_bytes(), Video::Frames::_allocator_bytes() ];
        Video::Kaleidoscope::_allocator_restore();
        Video::Frames::_allocator_restore();
    }
    is($asked{1}[0], $asked{10}[0], "this dist asks for the same bytes for 30 frames and for 300 ($asked{1}[0])");
    cmp_ok($asked{10}[1] - $asked{1}[1], '<=', 270 * 64, "and Video::Frames for $asked{1}[1] and $asked{10}[1], which is no more than a table row a frame apart");
}

done_testing;
