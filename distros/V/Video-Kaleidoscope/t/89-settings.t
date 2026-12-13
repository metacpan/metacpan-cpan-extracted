#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'scene-text.pl'));

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, size => 48);

# What a caller may say in the seed's place. For each: the value the seed
# would choose gives the seed's own frames, and another value changes what
# it names and nothing else.
my %kinds = (flat => [], tube => [ tube => 1 ], solid => [ solid => 1, mirrors => 'box' ]);
my %own = map { $_ => kaleidoscope(%how, @{ $kinds{$_} }) } keys %kinds;
sub frames { my ($k) = @_; join '', map { $k->frame($_) } 0, 7, 15, 29 }

# How many shapes, for a flat seed and a tube.
for my $kind (qw(flat tube)) {
    my $own = $own{$kind};
    my $count = $own->about->{shapes};
    is(frames(kaleidoscope(%how, @{ $kinds{$kind} }, shapes => $count)), frames($own), "$kind: as many shapes as the seed chose, said, give the seed's own frames ($count)");
    for my $said (6, $count - 3, $count + 5, 40) {
        my $k = kaleidoscope(%how, @{ $kinds{$kind} }, shapes => $said);
        is($k->about->{shapes}, $said, "$kind: $said shapes said are $said shapes");
        isnt(frames($k), frames($own), 'and another picture');
        my ($theirs, $mine) = ($k->_seen, $own->_seen);
        my $shared = $said < $count ? $said : $count;
        # The small ones sit on other shapes when there are other numbers
        # of them, so what a shape is is held, and not where it goes.
        my @what = qw(kind sides colour second style outline);
        is_deeply([ map { my $s = $_; [ @$s{@what} ] } @{ $theirs->{shapes} }[ 0 .. $shared - 1 ] ], [ map { my $s = $_; [ @$s{@what} ] } @{ $mine->{shapes} }[ 0 .. $shared - 1 ] ],
            "its first $shared shapes are what the seed's first $shared are");
        is_deeply([ @$theirs{qw(mirrors ground slide)} ], [ @$mine{qw(mirrors ground slide)} ], 'and its mirrors, its ground and its slide are the seed\'s own');
        ok($k->mirrors_hold(7)->{ok}, 'check one holds for it');
    }
}

# How many solids.
{
    my $own = $own{solid};
    my $count = $own->about->{solids};
    is(frames(kaleidoscope(%how, @{ $kinds{solid} }, solids => $count)), frames($own), "as many solids as the seed chose, said, give the seed's own frames ($count)");
    for my $said (1, 3, $count + 4, 16) {
        my $k = kaleidoscope(%how, @{ $kinds{solid} }, solids => $said);
        is($k->about->{solids}, $said, "$said solids said are $said solids");
        isnt(frames($k), frames($own), 'and another picture');
        my ($theirs, $mine) = ($k->_seen, $own->_seen);
        my $shared = $said < $count ? $said : $count;
        my @what = qw(making kind sides colour);
        is_deeply([ map { my $s = $_; [ @$s{@what} ] } @{ $theirs->{solids} }[ 0 .. $shared - 1 ] ], [ map { my $s = $_; [ @$s{@what} ] } @{ $mine->{solids} }[ 0 .. $shared - 1 ] ],
            "its first $shared solids are what the seed's first $shared are");
        is_deeply([ @$theirs{qw(room size eye)} ], [ @$mine{qw(room size eye)} ], 'and its room and its eye are the seed\'s own');
        ok($k->mirrors_hold(7)->{ok}, 'check one holds for it');
    }
}

# How many times through its motions in the loop.
for my $kind (sort keys %kinds) {
    my $own = $own{$kind};
    my %made = map { $_ => kaleidoscope(%how, @{ $kinds{$kind} }, seconds => 2, rate => 12, motion => $_) } 0 .. 3;
    my $plain = kaleidoscope(%how, @{ $kinds{$kind} }, seconds => 2, rate => 12);
    is($plain->about->{motion}, 1, "$kind: where it is not said the motion is once") if $kind eq 'flat';
    is(join('', map { $made{1}->frame($_) } 0 .. 23), join('', map { $plain->frame($_) } 0 .. 23), "$kind: motion of 1 is the seed's own, every frame");
    is($made{$_}->about->{motion}, $_, "$kind: motion of $_ is said back") for 0, 2, 3;
    is($made{$_}->frame(0), $plain->frame(0), "$kind: with motion of $_ the first frame is the seed's own first") for 0, 2, 3;
    # Twice as fast: its frame n is the seed's frame 2n, for a seed with
    # no eye. An eye goes round once whatever the motion is.
    if ($kind eq 'flat') {
        is(scalar(grep { $made{2}->frame($_) ne $plain->frame(2 * $_ % 24) } 0 .. 23), 0, 'flat: with motion of 2 frame n is the seed\'s frame 2n');
        is(scalar(grep { $made{3}->frame($_) ne $plain->frame(3 * $_ % 24) } 0 .. 23), 0, 'and with 3 its frame 3n');
        is(scalar(grep { $made{0}->frame($_) ne $plain->frame(0) } 0 .. 23), 0, 'and with 0 every frame is the first');
    } else {
        isnt($made{2}->frame(5), $plain->frame(5), "$kind: with motion of 2 a frame within the loop is another");
        isnt($made{0}->frame(5), $made{0}->frame(0), "$kind: with motion of 0 the eye still goes round");
    }
    ok($made{$_}->mirrors_hold(5)->{ok}, "$kind: check one holds with motion of $_") for 0, 3;
}

# An eye that stays, and its lens.
for my $kind (qw(tube solid)) {
    my $own = $own{$kind};
    my $about = $own->about;
    is($about->{eye}, 'round', "$kind: where it is not said the eye goes round");
    cmp_ok($about->{lens}, '>=', 30, "$kind: its lens is $about->{lens} hundredths of the frame's side");
    is(frames(kaleidoscope(%how, @{ $kinds{$kind} }, eye => 'round')), frames($own), "$kind: an eye that goes round, said, gives the seed's own frames");
    is(frames(kaleidoscope(%how, @{ $kinds{$kind} }, lens => $about->{lens})), frames($own), "$kind: the lens the seed has, said, gives the seed's own frames");
    my $still = kaleidoscope(%how, @{ $kinds{$kind} }, eye => 'still');
    is($still->about->{eye}, 'still', "$kind: an eye that stays says so");
    is($still->frame(0), $own->frame(0), 'its first frame is the seed\'s own first');
    isnt($still->frame(12), $own->frame(12), 'and a later one is not, since the seed\'s eye has moved by then');
    isnt($still->frame(12), $still->frame(0), 'what it looks at still moves');
    is(kaleidoscope(%how, @{ $kinds{$kind} }, eye => 'still', motion => 0)->frame(12), $own->frame(0), 'and with no motion either, every frame is the first');
    for my $lens ($about->{lens} - 20, $about->{lens} + 40) {
        my $k = kaleidoscope(%how, @{ $kinds{$kind} }, lens => $lens);
        is($k->about->{lens}, $lens, "$kind: a lens of $lens said is its lens");
        isnt($k->frame(0), $own->frame(0), 'and another picture');
        ok($k->mirrors_hold(7)->{ok}, 'in which check one holds');
    }
    is(kaleidoscope(%how, @{ $kinds{$kind} }, lens => 30)->about->{lens}, 30, "$kind: the shortest lens is 30");
    is(kaleidoscope(%how, @{ $kinds{$kind} }, lens => 400)->about->{lens}, 400, 'and the longest 400');
}
is($own{flat}->about->{eye}, undef, 'a flat kaleidoscope has no eye');
is($own{flat}->about->{lens}, undef, 'and no lens');

# Of the whole chain for every seed it is of, or of one seed for itself.
{
    my %chain = (colours => \@colours, size => 48, rate => 10, seconds => 2, blend => 1);
    my $all = kaleidoscope(%chain, shapes => 9, solids => 3, motion => 2, eye => 'still', lens => 150, length => 500,
        seeds => [ 'tulip', { seed => 'amber', tube => 1 }, { seed => 'glass', solid => 1 } ]);
    my @parts = @{ $all->about->{parts} };
    is_deeply([ map { $_->{shapes} } @parts ], [ 9, 9, undef ], 'shapes said of a chain are of its flat seed and its tube');
    is_deeply([ map { $_->{solids} } @parts ], [ undef, undef, 3 ], 'solids of its solid seed');
    is_deeply([ map { $_->{motion} } @parts ], [ 2, 2, 2 ], 'motion of every seed');
    is_deeply([ map { $_->{eye} } @parts ], [ undef, 'still', 'still' ], 'an eye of the two that have one');
    is_deeply([ map { $_->{lens} } @parts ], [ undef, 150, 150 ], 'and so a lens');
    is_deeply([ map { $_->{length} } @parts ], [ undef, 500, undef ], 'and a length of the tube alone');
    ok($all->mirrors_hold($_)->{ok}, "check one holds in it at frame $_") for 5, 15, 35, 55;
    my $each = kaleidoscope(%chain, motion => 3, shapes => 30, seeds => [ { seed => 'tulip', shapes => 8, motion => 0 }, { seed => 'amber', tube => 1, lens => 90, eye => 'still', length => 350 },
        { seed => 'glass', solid => 1, solids => 2, lens => 200, motion => undef } ]);
    @parts = @{ $each->about->{parts} };
    is_deeply([ map { [ map { $_ // '-' } @$_{qw(shapes solids motion eye lens length)} ] } @parts ],
        [ [ 8, '-', 0, '-', '-', '-' ], [ 30, '-', 3, 'still', 90, 350 ], [ '-', 2, 3, 'round', 200, '-' ] ], 'what a seed says of itself is that seed\'s, and the rest is as the whole says');
    is($each->frame(3), kaleidoscope(%chain, seed => 'tulip', shapes => 8, motion => 0)->frame(3), 'and its frame outside a blend is the frame of that seed made alone so');
}

# A seed's own counts, said, are the seed's own for many seeds.
{
    my $differ = 0;
    for my $n (1 .. 12) {
        my %with = (%how, seed => "seed $n");
        my $flat = kaleidoscope(%with);
        $differ++ unless kaleidoscope(%with, shapes => $flat->about->{shapes}, motion => 1)->frame(9) eq $flat->frame(9);
        my $solid = kaleidoscope(%with, solid => 1);
        my $about = $solid->about;
        $differ++ unless kaleidoscope(%with, solid => 1, solids => $about->{solids}, lens => $about->{lens}, eye => 'round', motion => 1)->frame(9) eq $solid->frame(9);
        my $tube = kaleidoscope(%with, tube => 1);
        $about = $tube->about;
        $differ++ unless kaleidoscope(%with, tube => 1, shapes => $about->{shapes}, lens => $about->{lens}, length => $about->{length}, eye => 'round', motion => 1)->frame(9) eq $tube->frame(9);
    }
    is($differ, 0, 'for 12 seeds, flat, solid and down a tube, everything the seed chose said back to it gives the seed\'s own frame');
}

done_testing;
