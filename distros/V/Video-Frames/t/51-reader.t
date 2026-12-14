#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer reader coded rgba);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @names = qw(discs bars blend edges noise-8);
my @frames = map { TestFrames::frame($_, 70, 50) } @names;
{
    my $video = writer(path('v.mp4'), width => 70, height => 50, frames => 5, rate => [ 30000, 1001 ]);
    $video->frame($_) for @frames;
    $video->end;
}

my $back = reader(path('v.mp4'));
is_deeply($back->info, { width => 70, height => 50, rate => [ 30000, 1001 ], frames => 5, rotation => 0 }, 'info: the size shown and not the size coded, the rate as a fraction, the count, and no rotation');
isnt($back->info, $back->info, 'each asking of info is a hash of the caller\'s own');

for my $n (0 .. 4) {
    my $planes = $back->planes($n);
    is_deeply([ @$planes{qw(width height)}, map { length $planes->{$_} } qw(y cb cr) ], [ 70, 50, 3500, 875, 875 ], "frame $n: planes of the size shown") if $n == 0;
    is_deeply($planes, coded($frames[$n], width => 70, height => 50), "frame $n: exactly coded() of what was written");
    is($back->frame($n), rgba($planes), 'and frame() is those planes as pixels');
}
is(length $back->frame(4), 70 * 50 * 4, 'a frame is four bytes a pixel');
is($back->frame('2'), $back->frame(2.0), 'a frame number is a whole number however it is spelt');

# most.
is(reader(path('v.mp4'), most => 3500)->info->{frames}, 5, 'a reader that will hold exactly the pixels of a frame is given');
ok(!eval { reader(path('v.mp4'), most => 3499); 1 }, 'and one that will hold a pixel fewer is not');
is(reader(path('v.mp4'), most => undef)->info->{width}, 70, 'most of undef is most not given');

# The file can go once it is open, and the reader still reads it, where
# the system keeps a file that is open. Where it does not, the words say
# what could not be read.
SKIP: {
    skip 'a file that is open cannot be removed here', 2 if $^O eq 'MSWin32' || $^O eq 'cygwin';
    my $gone = reader(path('v.mp4'));
    rename path('v.mp4'), path('moved.mp4') or die;
    is($gone->frame(3), rgba(coded($frames[3], width => 70, height => 50)), 'a reader reads on from a file that has been moved');
    ok(!eval { reader(path('v.mp4')); 1 }, 'and a new reader of its old path is refused');
    rename path('moved.mp4'), path('v.mp4') or die;
}

# Many readers of one file, and readers that are let go.
{
    my @many = map { reader(path('v.mp4')) } 1 .. 20;
    is(scalar(grep { $_->frame(1) ne $back->frame(1) } @many), 0, 'twenty readers of one file read the same frame');
    @many = ();
    undef $back;
    is(Video::Frames::_allocator_live(), 0, 'and when they are let go nothing is held');
}

done_testing;
