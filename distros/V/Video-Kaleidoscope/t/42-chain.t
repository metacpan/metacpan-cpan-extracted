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
require(File::Spec->catfile($here, $_)) for qw(kaleidoscopes.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, size => 48, rate => 10);

# Many seeds, one after another, each for its own length: over the last
# of each the next comes in over it, and the first over the last, so that
# the whole chain is a loop.
my @seeds = ([ 'tulip', 3 ], [ 'amber', 2 ], [ 'glass', 4 ]);
my $chain = kaleidoscope(%how, seeds => \@seeds, blend => 1);
my @alone = map { kaleidoscope(%how, seed => $_->[0], seconds => $_->[1]) } @seeds;

# What a chain says of itself.
{
    my $about = $chain->about;
    is_deeply([ @$about{qw(seeds blend seconds frames)} ], [ 3, 1, 9, 90 ], 'a chain of 3, 2 and 4 seconds is 9 seconds, and 90 frames at 10 a second');
    is_deeply([ map { [ @$_{qw(begins frames)} ] } @{ $about->{parts} } ], [ [ 0, 30 ], [ 30, 20 ], [ 50, 40 ] ], 'each seed begins where the one before it ends');
    for my $n (0 .. 2) {
        my $one = $alone[$n]->about;
        my %part = %{ $about->{parts}[$n] };
        delete @part{qw(begins frames)};
        is_deeply(\%part, { map { $_ => $one->{$_} } keys %part }, "seed $n of the chain chose what it chooses alone ($one->{mirrors})");
    }
    is_deeply({ map { $_ => $about->{$_} } grep { !/\A(?:seeds|blend|parts|seconds|frames)\z/ } keys %$about },
        { map { $_ => $alone[0]->about->{$_} } grep { !/\A(?:seconds|frames)\z/ } keys %{ $alone[0]->about } }, 'and the rest of what it says is of its first seed');
}

# Outside a transition a frame of the chain is the frame of that seed
# alone. Within one, every byte of a pixel lies between the two seeds'.
sub between {
    my ($frame, $one, $two) = @_;
    my @f = unpack 'C*', $frame;
    my @a = unpack 'C*', $one;
    my @b = unpack 'C*', $two;
    my ($outside, $apart, $whole) = (0, 0, 0);
    for my $n (0 .. $#f) {
        my ($low, $high) = $a[$n] < $b[$n] ? ($a[$n], $b[$n]) : ($b[$n], $a[$n]);
        $outside++ if $f[$n] < $low - 1 || $f[$n] > $high + 1;
        $apart += abs($f[$n] - $b[$n]);
        $whole += abs($a[$n] - $b[$n]);
    }
    # How far the frame is from the second seed's, as a part of how far
    # the first seed's is: the two seeds move while one comes in, so the
    # distance alone says less than the part does.
    return ($outside, $whole ? $apart / $whole : 0);
}

{
    my @begins = (0, 30, 50);
    my @frames = (30, 20, 40);
    my ($differ, $pure, $outside, $blended, $rises, $same_as_either) = (0, 0, 0, 0, 0, 0);
    for my $n (0 .. 2) {
        my $next = ($n + 1) % 3;
        my $last = 1e12;
        for my $local (0 .. $frames[$n] - 1) {
            my $frame = $chain->frame($begins[$n] + $local);
            my $one = $alone[$n]->frame($local);
            if ($local < $frames[$n] - 10) {
                $pure++;
                $differ++ unless $frame eq $one;
                next;
            }
            # The next seed is at the end of its own loop while it comes in.
            my $left = $frames[$n] - $local;
            my $two = $alone[$next]->frame($frames[$next] - $left);
            my ($out, $apart) = between($frame, $one, $two);
            $blended++;
            $outside += $out;
            $rises++ if $apart >= $last;
            $last = $apart;
            $same_as_either++ if $frame eq $one || $frame eq $two;
        }
    }
    is($differ, 0, "outside a transition each of $pure frames of the chain is the frame of its seed alone");
    is($blended, 30, 'and 30 frames are of two seeds at once: a second for each of three transitions, the last back into the first');
    is($outside, 0, 'every byte of every pixel of those lies between the two seeds\' own');
    is($rises, 0, 'and each is nearer the next seed than the frame before it was');
    is($same_as_either, 0, 'and none is all of one seed');
    is($chain->frame(89), kaleidoscope(%how, seeds => \@seeds, blend => 1)->frame(89), 'a chain made twice is the same chain');
}

# Every pixel of a frame of two seeds is the bytes of its weights, which
# sum to the whole.
{
    my @rgb = TestKaleidoscopes::palette(@colours);
    my $frame = $chain->frame(25);
    my ($short, $wrong) = (0, 0);
    for my $j (map { 5 * $_ } 0 .. 9) {
        for my $i (0 .. 47) {
            my @w = $chain->_pixel('weights', 25, $i, $j);
            my $sum = 0;
            $sum += $_ for @w;
            $short++ unless $sum == 65536;
            my @bytes = map { my $b = $_; my $t = 32768; $t += $w[$_] * $rgb[$_][$b] for 0 .. $#w; int($t / 65536) } 0 .. 2;
            $wrong++ unless substr($frame, ($j * 48 + $i) * 4, 4) eq pack 'C4', @bytes, 255;
        }
    }
    is($short + $wrong, 0, 'a pixel of two seeds at once is the bytes of its weights, which sum to 65,536');
    is(length $chain->frame(25, size => 32), 32 * 32 * 4, 'and a frame of two seeds is drawn at another size as any frame is');
}

# A chain of one seed is that seed, and a blend of nothing is a cut.
{
    my $one = kaleidoscope(%how, seeds => [ [ 'tulip', 3 ] ], blend => 1);
    is_deeply($one->about, $alone[0]->about, 'a chain of one seed says what that seed says alone');
    is(scalar(grep { $one->frame($_) ne $alone[0]->frame($_) } 0 .. 29), 0, 'and every frame of it is that seed\'s');
    my $cut = kaleidoscope(%how, seeds => \@seeds, blend => 0);
    is($cut->frame(29), $alone[0]->frame(29), 'with a blend of nothing the last frame of a seed is all that seed');
    is($cut->frame(30), $alone[1]->frame(0), 'and the next frame is all the next');
    is($cut->about->{blend}, 0, 'and it says so');
    my $default = kaleidoscope(%how, seeds => [ 'tulip', 'amber' ], seconds => 2);
    is_deeply([ @{ $default->about }{qw(blend frames)} ], [ 1, 40 ], 'a seed with no length of its own has the length given for all, and the blend is a second where none is given');
    is($default->frame(5), kaleidoscope(%how, seed => 'tulip', seconds => 2)->frame(5), 'and plays as it does alone');
}

# Check one. Each seed that is showing is checked by itself, in its own
# mirrors.
{
    my @walls = map { $_->mirrors_hold(0)->{walls} } @alone;
    my $held = $chain->mirrors_hold(5);
    ok($held->{ok}, 'check one holds for a frame of one seed of a chain');
    is($held->{walls}, $walls[0], 'which has that seed\'s mirrors');
    $held = $chain->mirrors_hold(25);
    ok($held->{ok}, 'and for a frame of two seeds');
    is($held->{walls}, $walls[0] + $walls[1], 'which has the mirrors of both');
    is($held->{compared}, ($walls[0] + $walls[1]) * 48 * 48, 'every pixel compared in each');
    $held = $chain->mirrors_hold(85, size => 32);
    ok($held->{ok} && $held->{walls} == $walls[2] + $walls[0], 'the last seed is checked with the first, which it blends back into');
    is(scalar(grep { !$chain->mirrors_hold($_)->{ok} } map { 9 * $_ } 0 .. 9), 0, 'and it holds at ten frames along the chain');
    $chain->_wall_moved(0, 120);
    $held = $chain->mirrors_hold(25);
    ok(!$held->{ok} && $held->{first}{wall} == 0, 'the control: with a wall of the first seed moved, check one says so of that wall');
    $chain->_wall_moved(0, 0);
    ok($chain->mirrors_hold(25)->{ok}, 'and holds again with it put back');
}

# The video of a chain, and check two.
{
    my @called;
    my $made = $chain->write(path('chain.mp4'), each => sub { push @called, $_[0]; 1 });
    is($made->{frames}, 90, 'the video of a chain has every frame of it');
    is(scalar @called, 90, 'and each is called after every one');
    my $read = $chain->decodes(path('chain.mp4'));
    ok($read->{ok} && $read->{exact} == 90, 'check two holds for it, every frame exact');
    $chain->write(path('again.mp4'));
    is(WrittenFiles::digest_of(path('again.mp4')), WrittenFiles::digest_of(path('chain.mp4')), 'a chain written twice is the same bytes');
    ok(!kaleidoscope(%how, seeds => [ @seeds[ 1, 0, 2 ] ], blend => 1)->decodes(path('chain.mp4'))->{ok}, 'and a chain of the same seeds in another order is another video');
    is($chain->play(out => fileno(STDERR), in => fileno(STDERR)), undef, 'a chain is played like any kaleidoscope, and with no terminal not at all') unless -t STDERR;
}

# Memory: a fold for each seed, and nothing for its length.
{
    my %asked;
    for my $scale (1, 3) {
        Video::Kaleidoscope::_allocator_hook(-1);
        {
            my $k = kaleidoscope(%how, seeds => [ map { [ $_->[0], $scale * $_->[1] ] } @seeds ], blend => 1);
            $k->frame($_) for 0, 25, $k->about->{frames} - 1;
            $asked{$scale} = Video::Kaleidoscope::_allocator_bytes();
        }
        is(Video::Kaleidoscope::_allocator_live(), 0, 'a chain gives back all it took');
        Video::Kaleidoscope::_allocator_restore();
    }
    is($asked{1}, $asked{3}, "a chain three times as long asks for the same bytes ($asked{1})");
    Video::Kaleidoscope::_allocator_hook(-1);
    { my $counted = kaleidoscope(%how, seeds => \@seeds, blend => 1) }
    my $askings = Video::Kaleidoscope::_allocator_calls();
    my ($unsaid, $held) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Kaleidoscope::_allocator_hook($n);
        my $lived = eval { kaleidoscope(%how, seeds => \@seeds, blend => 1); 1 };
        $held++ if Video::Kaleidoscope::_allocator_live();
        $unsaid++ unless !$lived && $@ =~ /\Akaleidoscope: no memory at /;
    }
    Video::Kaleidoscope::_allocator_restore();
    is($unsaid + $held, 0, "with each of the $askings askings of a chain failing in turn, there is no memory, and nothing is left held");
}

done_testing;
