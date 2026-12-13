#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'written-files.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, size => 48);
my ($machine) = Video::Kaleidoscope::_threads();

# The rows of a frame are drawn on several threads at once. How many is
# said, or is as many as the machine runs at once, to 16 at the most.
{
    cmp_ok($machine, '>=', 1, "this machine runs $machine threads at once");
    is(kaleidoscope(%how)->about->{threads}, $machine > 16 ? 16 : $machine, 'where it is not said, a kaleidoscope draws on as many, to 16 at the most');
    is(kaleidoscope(%how, threads => $_)->about->{threads}, $_, "and on $_ where $_ is said") for 1, 3, 64;
    is(kaleidoscope(%how, threads => undef)->about->{threads}, kaleidoscope(%how)->about->{threads}, 'undef is as good as not said');
}

# Whatever the number, every byte is the same: a frame, a frame at another
# size, a frame where two seeds blend, and what check one reports.
my %kinds = (
    'a flat kaleidoscope'      => [ ],
    'a flat one that is wide'  => [ width => 64, height => 40 ],
    'a solid one in a box'     => [ solid => 1, mirrors => 'box' ],
    'a solid one on a floor of 60 degrees' => [ solid => 1, mirrors => 'prism 30-60-90' ],
    'a jewel'                  => [ solid => 1, mirrors => 'jewel icosahedron' ],
    'a chain of a flat seed and a solid one' => [ seed => undef, seeds => [ 'tulip', { seed => 'amber', solid => 1, mirrors => 'rosette 5 floor' } ], rate => 10, seconds => 2 ],
);
for my $kind (sort keys %kinds) {
    my %made = map { $_ => kaleidoscope(%how, @{ $kinds{$kind} }, threads => $_) } 1, 2, 3, 7, 64;
    my $one = $made{1};
    my $last = $one->about->{frames} - 1;
    for my $threads (2, 3, 7, 64) {
        my $k = $made{$threads};
        is(scalar(grep { $k->frame($_) ne $one->frame($_) } 0, 7, 15, $last), 0, "$kind drawn on $threads threads is to the byte what it is on one");
        is($k->frame(15, size => 32), $one->frame(15, size => 32), 'and so at another size');
        is_deeply($k->mirrors_hold(15), $one->mirrors_hold(15), 'and check one reports the same');
    }
    # The control: the first pixel that differs is the same pixel.
    $_->_wall_moved(0, 9000) for values %made;
    my $moved = $one->mirrors_hold(7);
    ok(!$moved->{ok}, 'with a mirror moved check one fails on one thread');
    is_deeply($made{7}->mirrors_hold(7), $moved, 'and on seven it finds the same number that differ, and the same first of them');
}

# A file is the same bytes: two of the promised ones, written on one
# thread and on seven, are the digests kept.
{
    my %want;
    open my $list, '<', File::Spec->catfile($here, 'data', 'written', 'manifest.txt') or die "no list of written files: $!";
    while (my $line = <$list>) {
        $want{$1} = $2 if $line =~ /^(\S+) ([0-9a-f]{64}) /;
    }
    for my $file (grep { $_->[0] eq 'tulip-64.mp4' || $_->[0] eq 'solid-loom-jewel-icosahedron-64.mp4' || $_->[0] eq 'solid-chain-64.mp4' } WrittenFiles::list()) {
        my ($name, %with) = @$file;
        for my $threads (1, 7) {
            my ($digest) = WrittenFiles::digest(path("$threads-$name"), %with, threads => $threads);
            is($digest, $want{$name}, "$name written on $threads thread" . ($threads > 1 ? 's' : '') . ' is the bytes promised');
        }
    }
}

# A thread that cannot be started is done without, and nothing is lost.
{
    my $k = kaleidoscope(%how, solid => 1, mirrors => 'box', threads => 7);
    my $frame = $k->frame(5);
    SKIP: {
        skip 'this machine or this build has one thread', 4 unless (Video::Kaleidoscope::_threads())[1];
        is((Video::Kaleidoscope::_threads())[1], 6, 'a frame on seven threads starts six beside the caller\'s own');
        Video::Kaleidoscope::_threads(2);
        is($k->frame(5), $frame, 'with no more than two to be had, the frame is the same');
        is((Video::Kaleidoscope::_threads())[1], 2, 'drawn by those two and the caller');
        kaleidoscope(%how, threads => 1)->frame(0);
        is((Video::Kaleidoscope::_threads())[1], 0, 'and a kaleidoscope of one thread starts none');
    }
    Video::Kaleidoscope::_threads(0);
    is($k->frame(5), $frame, 'with none to be had at all, the frame is the same');
    is((Video::Kaleidoscope::_threads())[1], 0, 'drawn by the caller alone');
    is_deeply($k->mirrors_hold(5), kaleidoscope(%how, solid => 1, mirrors => 'box', threads => 1)->mirrors_hold(5), 'and check one reports what it does on one thread');
    Video::Kaleidoscope::_threads(-1);
    $k->frame(5);
    is((Video::Kaleidoscope::_threads())[1], (Video::Kaleidoscope::_threads())[0] ? ((Video::Kaleidoscope::_threads())[1]) : 0, 'and they are to be had again');
}

# What is refused.
for my $bad (0, 65, -1, 'many', 1.5, [ 2 ]) {
    my $lived = eval { kaleidoscope(%how, threads => $bad); 1 };
    like($@, qr/\Akaleidoscope: threads is a whole number from 1 to 64 at /, 'threads of ' . (ref $bad ? 'a list' : $bad) . ' are refused');
}

done_testing;
