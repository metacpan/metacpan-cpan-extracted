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
require(File::Spec->catfile($here, $_)) for qw(scene-text.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, rate => 10, size => 48, zoom => 1);

# 2 to the power of a part of one: from a table, held to the power itself.
{
    is(Video::Kaleidoscope::_fixed('power', 0), 2 ** 30, '2 to the power of nought is one');
    is(Video::Kaleidoscope::_fixed('power', 65536), 2 ** 31, 'and to the power of one it is two');
    is(Video::Kaleidoscope::_fixed('power', 70000), 2 ** 31, 'as it is past one');
    is(Video::Kaleidoscope::_fixed('power', 32768), 1518500250, 'and to the power of a half it is the root of two');
    my ($worst, $falls, $last) = (0, 0, 0);
    for my $part (map { 13 * $_ } 0 .. 5041) {
        my $got = Video::Kaleidoscope::_fixed('power', $part);
        my $apart = abs($got - 2 ** ($part / 65536) * 2 ** 30);
        $worst = $apart if $apart > $worst;
        $falls++ if $got < $last;
        $last = $got;
    }
    cmp_ok($worst, '<', 130, sprintf 'over 5,042 parts it is never more than %.0f from the power, in 2 to the 30th', $worst);
    is($falls, 0, 'and never falls as the part rises');
}

# The rings of a frame. The first reaches past the corner of the frame, and
# each is the ratio times the one inside it. So far through a realm's time
# every ring has grown by the ratio to the power of how far.
for my $ratio (2, 4, 8) {
    my ($wrong, $compared) = (0, 0);
    for my $frame ([ 48, 48 ], [ 1080, 1080 ], [ 1920, 1080 ], [ 16, 4096 ]) {
        my $corner = int(sqrt($frame->[0] ** 2 + $frame->[1] ** 2));
        for my $part (0, 1, 21845, 32768, 50000, 65535) {
            my ($rings, $line, @each) = Video::Kaleidoscope::_zoom(@$frame, $ratio, $part);
            for my $k (0 .. 7) {
                my $want = $corner * 65536 * $ratio ** ($part / 65536 - $k);
                $compared++;
                $wrong++ if abs($each[ 2 * $k ] - $want) > 2 + $want / 100000;
                # A pixel there is two half pixels of a realm that reaches so far.
                $wrong++ if $each[ 2 * $k ] > 3 * 65536 && abs($each[ 2 * $k + 1 ] - 81920 * 131072 / $each[ 2 * $k ]) > 1;
            }
            $wrong++ unless $rings == grep { $each[ 2 * $_ ] > 3 * 65536 } 0 .. 7;
            my $side = $frame->[0] < $frame->[1] ? $frame->[0] : $frame->[1];
            $wrong++ unless $line == 65536 * (int($side / 120) < 2 ? 2 : int($side / 120));
        }
        # When a realm's time is up, each ring is where the one outside it was.
        my @ends = Video::Kaleidoscope::_zoom(@$frame, $ratio, 65535);
        my @begins = Video::Kaleidoscope::_zoom(@$frame, $ratio, 0);
        $wrong++ if grep { abs($ends[ 2 + 2 * ($_ + 1) ] - $begins[ 2 + 2 * $_ ]) > 1 + $begins[ 2 + 2 * $_ ] / 10000 } 0 .. 5;
    }
    is($wrong, 0, "with each realm $ratio times the one inside it, the edge of every ring of four frames is where the power says, to a part in 100,000 ($compared edges)");
}
is(scalar(() = Video::Kaleidoscope::_zoom(48, 48, 3, 0)), 0, 'there are no rings at a ratio of 3');
is(scalar(() = Video::Kaleidoscope::_zoom(48, 48, 4, 65536)), 0, 'nor a whole realm\'s time through one');
is(scalar(() = Video::Kaleidoscope::_zoom(0, 48, 4, 0)), 0, 'nor of a frame of no width');
is(scalar(() = Video::Kaleidoscope::_zoom(48, 4097, 4, 0)), 0, 'nor of one too high');

# A kaleidoscope that zooms in, of one seed: four realms made from it.
{
    my $k = kaleidoscope(%how);
    my $about = $k->about;
    is_deeply([ @$about{qw(zoom ratio realms frames seconds)} ], [ 1, 4, 4, 40, 4 ], 'one seed gives four realms, each four times the one inside it, and a second each');
    is_deeply([ @$about{qw(seeds blend)} ], [ undef, undef ], 'it says nothing of seeds or of a blend: it has realms, and each is inside the one before');
    is_deeply([ sort keys %$about ], [ qw(angle colours copies frames height look mirrors motion parts quality rate ratio realms seconds shapes size threads width zoom) ], 'and that is all it says');
    my @parts = @{ $about->{parts} };
    my $flat = kaleidoscope(%how, zoom => 0);
    is_deeply([ @{ $parts[0] }{qw(mirrors shapes)} ], [ @{ $flat->about }{qw(mirrors shapes)} ], 'the first realm is the seed\'s own flat kaleidoscope');
    is(SceneText::of($k->_seen), SceneText::of($flat->_seen), 'to the letter');
    for my $n (2 .. 4) {
        my $made = kaleidoscope(%how, zoom => 0, seed => "tulip\0$n")->about;
        is_deeply([ @{ $parts[ $n - 1 ] }{qw(mirrors shapes)} ], [ @$made{qw(mirrors shapes)} ], "realm $n is the flat kaleidoscope of the seed, a zero byte and $n");
    }
    is_deeply([ map { $_->{begins} } @parts ], [ 0, 10, 20, 30 ], 'each has its time in turn');
    is(kaleidoscope(%how, realms => 1)->about->{realms}, 1, 'one realm may be asked for, which is the seed inside itself');
    is(kaleidoscope(%how, realms => 7)->about->{frames}, 70, 'and seven');
    is(kaleidoscope(%how, ratio => 8)->about->{ratio}, 8, 'a ratio that is said is the ratio');
    is(kaleidoscope(colours => \@colours, seed => 'tulip', zoom => 1)->about->{size}, 1080, 'with no size it is 1080 a side');
    my $frame = $k->frame(3);
    is(length $frame, 48 * 48 * 4, 'a frame of it is four bytes a pixel');
    is(kaleidoscope(%how)->frame(3), $frame, 'and the same from another made the same');
    isnt($k->frame(4), $frame, 'the next frame is another picture');
    isnt(kaleidoscope(%how, ratio => 2)->frame(3), $frame, 'and so is the same at another ratio');
    is(kaleidoscope(%how, threads => 1)->frame(3), kaleidoscope(%how, threads => 7)->frame(3), 'it is the same bytes on one thread and on seven');
    is(length $k->frame(3, size => 32), 32 * 32 * 4, 'a frame at another size is of that size');
    is(length kaleidoscope(%how, width => 64, height => 40)->frame(3), 64 * 40 * 4, 'and it may be wider than it is high');
}

# With seeds, each seed is a realm, in order, and after the last the first.
{
    my $k = kaleidoscope(%how, seed => undef, seeds => [ 'tulip', [ 'amber', 2 ], { seed => 'glass', mirrors => '60-60-60', shapes => 9 } ]);
    my $about = $k->about;
    is_deeply([ @$about{qw(realms frames)} ], [ 3, 40 ], 'three seeds are three realms, each for as long as it says');
    is_deeply([ map { $_->{mirrors} } @{ $about->{parts} } ], [ kaleidoscope(%how, zoom => 0)->about->{mirrors}, kaleidoscope(%how, zoom => 0, seed => 'amber')->about->{mirrors}, '60-60-60' ],
        'with the mirrors each seed chooses, or says');
    is($about->{parts}[2]{shapes}, 9, 'and the shapes it says');
    # The ring that reaches past the frame is the realm whose time it is,
    # the ring inside that the next, and so on round the seeds.
    my (%seen, $wrong);
    for my $frame (0, 5, 10, 25, 30, 39) {
        my $whose = $frame < 10 ? 0 : $frame < 30 ? 1 : 2;
        for my $j (map { 4 * $_ } 0 .. 11) {
            for my $i (map { 4 * $_ } 0 .. 11) {
                my ($ring, $realm, $x, $y, $inked) = $k->_pixel('ring', $frame, $i, $j);
                $wrong++ unless $realm == ($whose + $ring) % 3;
                $wrong++ unless $inked <= 256;
                # No place is further out in its realm than a realm reaches, but in the first ring.
                $wrong++ if $ring && sqrt($x ** 2 + $y ** 2) > 81920 * 1.01;
                $seen{$ring}++;
            }
        }
    }
    is($wrong, undef, 'at six moments the ring that reaches past the frame is the realm whose time it is, and each ring inside is the next realm round');
    cmp_ok(scalar(keys %seen), '>=', 3, 'three rings or more are on the frame at once (' . join(' ', map { "$seen{$_} in ring $_" } sort keys %seen) . ')');
    is(scalar(() = $k->_pixel('ring', 0, 48, 0)), 0, 'a pixel the frame has not got is in no ring');
    is(scalar(() = kaleidoscope(%how, zoom => 0)->_pixel('ring', 0, 1, 1)), 0, 'and a kaleidoscope that does not zoom has none');
}

# What is in a ring is that seed's own realm, whatever is in the others.
{
    my %two = (%how, seed => undef, size => 64);
    my $one = kaleidoscope(%two, seeds => [ 'tulip', 'amber' ]);
    my $other = kaleidoscope(%two, seeds => [ 'tulip', 'glass' ]);
    my ($same, $differ, $outer, $inner) = (0, 0, 0, 0);
    my ($a, $b) = ($one->frame(3), $other->frame(3));
    for my $j (0 .. 63) {
        for my $i (0 .. 63) {
            my ($ring, undef, undef, undef, $inked) = $one->_pixel('ring', 3, $i, $j);
            my $equal = substr($a, ($j * 64 + $i) * 4, 4) eq substr($b, ($j * 64 + $i) * 4, 4);
            if ($ring == 0) {
                $outer++;
                $same++ if $equal;
            } elsif ($ring == 1 && !$inked) {
                $inner++;
                $differ++ unless $equal;
            }
        }
    }
    is($same, $outer, "with another seed inside it, the $outer pixels of the outer ring are the same to the byte");
    cmp_ok($differ, '>', $inner / 2, "and most of the $inner of the ring inside are not");
    # The ink line between two rings is ink.
    my ($lined, $ink) = (0, 0);
    for my $j (0 .. 63) {
        for my $i (0 .. 63) {
            next unless ($one->_pixel('ring', 3, $i, $j))[4] == 256;
            $lined++;
            $ink++ if substr($a, ($j * 64 + $i) * 4, 4) eq "\x16\x16\x1e\xff";
        }
    }
    cmp_ok($lined, '>', 20, "$lined pixels are wholly on the line between two rings");
    is($ink, $lined, 'and every one of them is ink');
}

# Check one. For a rosette every mirror passes through the middle, and the
# check is whole. For a tiling it holds each pixel to its image in its own
# realm's picture.
for my $named ('rosette 6', 'rosette 11', 'rectangle', '45-45-90', '60-60-60', '30-60-90', undef) {
    my $what = $named // 'what each seed chooses';
    my $k = kaleidoscope(%how, ($named ? (mirrors => $named) : ()));
    my $most = 0;
    for my $part (@{ $k->about->{parts} }) {
        my $walls = $part->{mirrors} eq 'rosette' ? 2 : $part->{mirrors} eq 'rectangle' ? 4 : 3;
        $most = $walls if $walls > $most;
    }
    for my $frame (0, 13, 39) {
        my $held = $k->mirrors_hold($frame);
        ok($held->{ok} && $held->{walls} == $most && $held->{compared} == $most * 48 * 48, "zooming into realms of $what, check one holds at frame $frame in $most mirrors")
            or diag "$held->{differ} of $held->{compared} differ, walls $held->{walls}";
    }
    ok($k->mirrors_hold(13, size => 32)->{ok}, 'and at another size');
    $k->_wall_moved(1, 7000);
    my $moved = $k->mirrors_hold(13);
    ok(!$moved->{ok} && $moved->{first}{wall} == 1, 'with the second mirror of every realm moved it fails, and names that mirror');
    $k->_wall_moved(1, 0);
    ok($k->mirrors_hold(13)->{ok}, 'and holds again with it put back');
}
{
    my $k = kaleidoscope(%how, mirrors => 'rosette 5');
    $k->_wall_moved(0, 2 ** 30);
    ok(!eval { $k->mirrors_hold(0); 1 } && $@ =~ /\Amirrors_hold: /, 'a mirror moved out of reach is refused');
}

# The settings a flat seed takes are a realm's too.
{
    my $own = kaleidoscope(%how);
    is(kaleidoscope(%how, motion => 1)->frame(7), $own->frame(7), 'motion of 1 is the seeds\' own');
    isnt(kaleidoscope(%how, motion => 0)->frame(7), $own->frame(7), 'with no motion the shapes are still as it zooms');
    isnt(kaleidoscope(%how, motion => 0)->frame(7), kaleidoscope(%how, motion => 0)->frame(8), 'and it zooms all the same');
    is_deeply([ map { $_->{shapes} } @{ kaleidoscope(%how, shapes => 8)->about->{parts} } ], [ 8, 8, 8, 8 ], 'shapes said are the shapes of every realm');
    my $still = $own->still(path('zoom.png'), frame => 7);
    is_deeply([ @$still{qw(width height)} ], [ 48, 48 ], 'a frame of it is written as a still');
}

# The video, and check two.
{
    my $k = kaleidoscope(%how, size => 64, realms => 2);
    my $made = $k->write(path('zoom.mp4'));
    is($made->{frames}, 20, 'a kaleidoscope that zooms in is written');
    my $read = $k->decodes(path('zoom.mp4'));
    ok($read->{ok} && $read->{exact} == 20, 'and check two holds on it, every frame exact') or diag "largest $read->{largest} of $read->{bound}";
    $k->write(path('again.mp4'));
    is(WrittenFiles::digest_of(path('again.mp4')), WrittenFiles::digest_of(path('zoom.mp4')), 'written twice it is the same bytes');
    is($k->play(out => fileno(STDERR), in => fileno(STDERR)), undef, 'with no terminal it is not played') unless -t STDERR;
}

# Memory: no table of where each pixel folds to.
{
    Video::Kaleidoscope::_allocator_hook(-1);
    {
        my $k = kaleidoscope(%how, size => 96);
        $k->frame($_) for 0, 13;
        cmp_ok(Video::Kaleidoscope::_allocator_bytes(), '<', 96 * 96 * 4 + 400_000, 'a kaleidoscope that zooms in asks for a frame and for itself, and for no fold');
    }
    is(Video::Kaleidoscope::_allocator_live(), 0, 'and gives back all it took');
    Video::Kaleidoscope::_allocator_restore();
}

# What is refused.
for my $bad (
    [ 'a ratio of 3', qr/\Akaleidoscope: ratio is 2, 4 or 8 at /, ratio => 3 ],
    [ 'a ratio of 16', qr/\Akaleidoscope: ratio is a whole number from 2 to 8 at /, ratio => 16 ],
    [ 'a ratio and no zoom', qr/\Akaleidoscope: ratio is of a kaleidoscope that zooms in, and this is not one at /, zoom => 0, ratio => 4 ],
    [ 'realms and no zoom', qr/\Akaleidoscope: realms is of a kaleidoscope that zooms in, and this is not one at /, zoom => undef, realms => 4 ],
    [ 'no realms', qr/\Akaleidoscope: realms is a whole number from 1 to 64 at /, realms => 0 ],
    [ 'sixty-five realms', qr/\Akaleidoscope: realms is a whole number from 1 to 64 at /, realms => 65 ],
    [ 'realms with seeds', qr/\Akaleidoscope: realms is how many are made from one seed, and seeds are each a realm already at /, seed => undef, seeds => [ 'a', 'b' ], realms => 2 ],
    [ 'a blend', qr/\Akaleidoscope: a kaleidoscope that zooms in has no blend: each realm is inside the one before it at /, blend => 1 ],
    [ 'a solid zoom', qr/\Akaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube at /, solid => 1 ],
    [ 'a zoom down a tube', qr/\Akaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube at /, tube => 1 ],
    [ 'one solid seed in it', qr/\Akaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube at /, seed => undef, seeds => [ 'a', { seed => 'b', solid => 1 } ] ],
    [ 'an eye', qr/\Akaleidoscope: eye is of a solid seed or one seen down a tube, and no seed here is one at /, eye => 'still' ],
    [ 'a room', qr/\Akaleidoscope: mirrors is one of rosette, /, mirrors => 'box' ],
) {
    my ($what, $want, @with) = @$bad;
    my $lived = eval { kaleidoscope(%how, @with); 1 };
    like($@, $want, "$what is refused");
}
ok(!eval { Video::Kaleidoscope::_kaleidoscope(%how, mirrors => [ 1, 0, 1, 1, 4, 1, 1, 0, 1 ]); 1 } && $@ =~ /\Akaleidoscope: /, 'mirrors that are no mirrors make no realm');
ok(Video::Kaleidoscope::_kaleidoscope(%how, mirrors => [ 1, 0, 2, 1, 4, 2, 3, 1, 2 ])->mirrors_hold(3)->{ok}, 'and mirrors given as nine numbers are the mirrors of every realm');
ok(!eval { kaleidoscope(%how)->tile(path('none.png')); 1 } && $@ =~ /\Atile: only a kaleidoscope of one flat seed/, 'and it has no tile');

done_testing;
