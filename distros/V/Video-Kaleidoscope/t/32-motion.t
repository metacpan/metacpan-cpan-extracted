#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'scene-text.pl'));

sub scene { Video::Kaleidoscope::_scene(@_) }
sub at    { [ Video::Kaleidoscope::_path_at(@_) ] }

my @seeds = SceneText::seeds();

# The scene at frame n + N is the scene at frame n: where each shape is,
# how it is turned and how swollen.
for my $frames (30, 300, 301) {
    my ($differ, $compared) = (0, 0);
    for my $seed (@seeds) {
        my $shapes = @{ scene(@$seed)->{shapes} };
        for my $shape (0 .. $shapes - 1) {
            for my $n (0 .. $frames - 1) {
                $compared++;
                $differ++ unless "@{ at(@$seed, $shape, $n, $frames) }" eq "@{ at(@$seed, $shape, $n + $frames, $frames) }";
            }
        }
    }
    is($differ, 0, "in a loop of $frames frames every shape of six seeds is at frame n + $frames where it was at frame n ($compared compared)");
}

# The last frame leads into the first. The move a shape makes from the
# last frame to the first is a move like the others: no larger than the
# largest of them and no smaller than the smallest, to the rounding of a
# place, which is 4 parts in 65,536.
{
    my $frames = 300;
    my ($outside, $still, $shapes_seen, $largest, $turn_outside) = (0, 0, 0, 0, 0);
    for my $seed (@seeds) {
        my $shapes = @{ scene(@$seed)->{shapes} };
        for my $shape (0 .. $shapes - 1) {
            my @place = map { at(@$seed, $shape, $_, $frames) } 0 .. $frames - 1;
            my (@move, @turned);
            for my $n (0 .. $frames - 1) {
                my ($from, $to) = @place[ $n, ($n + 1) % $frames ];
                push @move, sqrt(($to->[0] - $from->[0]) ** 2 + ($to->[1] - $from->[1]) ** 2);
                # How far it turned, as the shorter way round.
                my $turn = ($to->[2] - $from->[2]) % 4294967296;
                $turn -= 4294967296 if $turn > 2147483648;
                push @turned, $turn;
            }
            my $wrap = pop @move;
            my ($least, $most) = (sort { $a <=> $b } @move)[ 0, -1 ];
            $outside++ if $wrap > $most + 4 || $wrap < $least - 4;
            $still++ unless $most > 0;
            $largest = $most if $most > $largest;
            my $turn_wrap = pop @turned;
            my ($turn_least, $turn_most) = (sort { $a <=> $b } @turned)[ 0, -1 ];
            $turn_outside++ if $turn_wrap > $turn_most || $turn_wrap < $turn_least;
            $shapes_seen++;
        }
    }
    is($outside, 0, "the move from the last frame to the first is a move like the others, for $shapes_seen shapes");
    is($turn_outside, 0, 'and so is how far each turns');
    is($still, 0, 'and every shape moves');
    cmp_ok($largest, '<', 65536 / 20, sprintf 'the largest move between two frames of 300 is %.1f parts in 65,536, which is under a twentieth of the cell', $largest);
}

# Every shape moves: none has both of its whole numbers nought.
{
    my $still = 0;
    for my $seed (@seeds) {
        $still += grep { !$_->{times_x} && !$_->{times_y} } @{ scene(@$seed)->{shapes} };
    }
    is($still, 0, 'no shape of the six seeds crosses and climbs no times at all');
}

# One seed gives one scene.
{
    is(SceneText::of(scene('tulip', 3)), SceneText::of(scene('tulip', 3)), 'one seed gives one scene, every time');
    isnt(SceneText::of(scene('tulip', 3)), SceneText::of(scene('tulip ', 3)), 'another seed gives another');
    isnt(SceneText::of(scene('tulip', 3)), SceneText::of(scene('Tulip', 3)), 'and so does the same word with a capital');
    my ($three, $four) = (scene('tulip', 3), scene('tulip', 4));
    is_deeply($three->{mirrors}, $four->{mirrors}, 'one more colour leaves the mirrors as they were');
    is_deeply([ map { $_->{kind} } @{ $three->{shapes} } ], [ map { $_->{kind} } @{ $four->{shapes} } ], 'and the kinds of the shapes');
    is(scene('tulip', 1), undef, 'there is no scene of one colour');
    is(scene('tulip', 17), undef, 'nor of seventeen');
}

# A draw added to one stream moves no other.
{
    my ($plain, $extra) = (scene('tulip', 3), scene('tulip', 3, 1));
    my @shape = qw(kind size other sides first second third solid rim bands contour inset hollow across far to);
    my @path  = qw(middle_x middle_y reach_x reach_y times_x times_y begin_x begin_y begin_turn spin swells depth);
    is_deeply($plain->{mirrors}, $extra->{mirrors}, 'with one more draw taken from motion the mirrors are the same');
    is_deeply($plain->{ground}, $extra->{ground}, 'and the ground');
    is_deeply([ map { my $s = $_; [ @$s{@shape} ] } @{ $plain->{shapes} } ], [ map { my $s = $_; [ @$s{@shape} ] } @{ $extra->{shapes} } ], 'and every shape');
    isnt(join(' ', map { @$_{@path} } @{ $plain->{shapes} }), join(' ', map { @$_{@path} } @{ $extra->{shapes} }), 'and only how they move is not');
    is_deeply($plain->{slide}, $extra->{slide}, 'the slide of the whole is the same');
}

# For 10,000 seeds every number of a scene is inside the range the one
# table gives it, and each kind comes up as often as it should.
{
    my %range;
    my @ranges = Video::Kaleidoscope::_ranges();
    while (my ($name, $least, $most) = splice @ranges, 0, 3) {
        $range{$name} = [ $least, $most ];
    }
    is(scalar keys %range, 45, 'the table of ranges has 45 rows');
    my $inside = sub { my ($name, $value) = @_; $value >= $range{$name}[0] && $value <= $range{$name}[1] };
    my (%outside, %kind, %shape, %copies, %reached, $shapes_total, $rimmed, $striped, $contoured, %counted, %style, %sides, $could_hollow, $hollowed, $clear, $front);
    my %ring = (rectangle => 4, '45-45-90' => 4, '60-60-60' => 12, '30-60-90' => 12);
    my %part = map { $_ => 1 } '1/2', '2/5', '1/3', '1/4', '1/5', '1/6';
    my %form = map { $_ => 1 } '1/1', '3/4', '2/3', '1/2';
    my %other = (ring => 'ring width', bar => 'bar width', cross => 'cross width', arc => 'arc width');
    my %of_size = (petal => 'petal apart', crescent => 'crescent bite', star => 'star inner', flower => 'flower lobe',
                   rhombus => 'rhombus across', drop => 'drop long', pie => 'pie open');
    my %hollows = map { $_ => 1 } qw(disc polygon petal star flower rhombus drop pie);
    for my $seed (1 .. 10_000) {
        my $colours = 2 + $seed % 15;
        my $scene = scene("seed $seed", $colours);
        my $m = $scene->{mirrors};
        $kind{ $m->{kind} }++;
        if ($m->{kind} eq 'rosette') {
            my $n = $m->{copies};
            $copies{$n}++;
            my $ring = $n % 4 == 0 ? $n : $n % 2 == 0 ? 2 * $n : 4 * $n;
            $outside{'a rosette'}++ unless $n >= 4 && $n <= 12 && $m->{turn} < $ring;
        } else {
            $outside{'a chamber'}++ unless $part{"$m->{part_upper}/$m->{part_lower}"} && $form{"$m->{shape_upper}/$m->{shape_lower}"}
                && $m->{turn} % 2 == 0 && $m->{turn} < 2 * $ring{ $m->{kind} } && $m->{corner} < ($m->{kind} eq 'rectangle' ? 4 : 3) && $m->{tall} <= 1;
            $outside{'a chamber that is no rectangle'}++ if $m->{kind} ne 'rectangle' && ("$m->{shape_upper}/$m->{shape_lower}" ne '1/1' || $m->{tall});
        }
        # The ground: every colour given, once each, in a ring, and two
        # waves of which something moves.
        my $g = $scene->{ground};
        $outside{'the ring of the ground'}++ unless join(' ', sort { $a <=> $b } @{ $g->{order} }) eq join(' ', 0 .. $colours - 1);
        $outside{'the ground'}++ unless $inside->('ground depth', $g->{depth} / 65536) && $inside->('ground drift', $g->{drift})
            && !grep { !$inside->('ground waves', $_->[2]) || !$inside->('ground turns', $_->[3]) } @{ $g->{waves} };
        $outside{'a ground that is still'}++ unless $g->{drift} || $g->{waves}[0][3] || $g->{waves}[1][3];
        my @shapes = @{ $scene->{shapes} };
        $outside{'how many shapes'}++ unless $inside->('shapes', scalar @shapes);
        $counted{ scalar @shapes }++;
        # How the whole plane moves.
        my $slide = $scene->{slide};
        $outside{slide}++ unless $inside->('slide', $slide->{reach_x}) && $inside->('slide', $slide->{reach_y}) && $inside->('slide rock', $slide->{rock});
        # The ranks: the base, three that are large, three in five of the
        # rest of a middle size, and the small, which are ornaments.
        my $first_small = 4 + int((@shapes - 4) * 3 / 5);
        # Colours are dealt to the shapes two at a time: none is dealt
        # twice before every one has been dealt once.
        my @dealt = map { @$_{qw(first second)} } @shapes;
        my %first_round = map { $_ => 1 } @dealt[ 0 .. $colours - 1 ];
        $outside{'colours dealt'}++ unless keys %first_round == $colours;
        for my $n (0 .. $#shapes) {
            my $s = $shapes[$n];
            my $rank = $n == 0 ? 50 : $n < 4 ? 32 : $n < $first_small ? 20 : 8;
            my $within = sub { my ($name, $value) = @_; $value >= $range{$name}[0] - 2 && $value <= $range{$name}[1] + 2 };
            $shape{ $s->{kind} }++;
            $shapes_total++;
            # The four at the back hide what is behind them, and so do
            # three in four of the rest.
            $outside{solid}++ unless $s->{solid} == 256 || ($n >= 4 && $inside->('solid', $s->{solid}));
            if ($n >= 4) {
                $front++;
                $clear++ if $s->{solid} < 256;
            }
            # An ornament sits on one of the middle shapes and goes where
            # it goes.
            if ($n >= $first_small) {
                my $on = $shapes[ 4 + ($n - $first_small) % ($first_small - 4) ];
                $outside{'an ornament off its shape'}++ if grep { $s->{$_} != $on->{$_} } qw(middle_x middle_y reach_x reach_y times_x times_y begin_x begin_y);
            }
            $outside{sides}++ unless $s->{sides} >= 3 && $s->{sides} <= 8;
            $sides{ $s->{sides} }++;
            $outside{colours}++ if grep { $_ >= $colours } @$s{qw(first second)};
            $outside{ink}++ unless $s->{third} == $colours;
            $outside{ $s->{kind} }++ unless $within->($s->{kind}, $s->{size} * 10 / $rank);
            $outside{ $other{ $s->{kind} } }++ if $other{ $s->{kind} } && !$within->($other{ $s->{kind} }, $s->{other} * 10 / $rank);
            if (my $name = $of_size{ $s->{kind} }) {
                my $share = $s->{other} * 65536 / $s->{size};
                $outside{$name}++ unless $share >= $range{$name}[0] - 64 && $share <= $range{$name}[1] + 64;
            }
            $outside{rim}++ unless $s->{rim} == 0 || $inside->('rim', $s->{rim});
            $outside{bands}++ unless $s->{bands} == 0 || $inside->('bands', $s->{bands});
            $rimmed++ if $s->{rim};
            $outside{contour}++ if $s->{contour} && !$s->{bands};
            # A band along its edge, for the kinds that can be one.
            $could_hollow++ if $hollows{ $s->{kind} };
            if ($s->{hollow}) {
                my $share = $s->{hollow} * 65536 / $s->{size};
                $hollowed++;
                $outside{hollow}++ unless $hollows{ $s->{kind} } && $share >= $range{hollow}[0] - 64 && $share <= $range{hollow}[1] + 64;
            }
            # Its style, one of eight, read back from what it left.
            my $style = $s->{inset} ? 'inset' : $s->{contour} ? 'contour' : $s->{bands} ? 'stripes' : $s->{to} == 1 ? 'glow'
                      : $s->{to} == 2 ? ($s->{across} ? 'shade' : 'rounded') : 'plain';
            $style{$style}++ if $n >= 4;
            $outside{style}++ unless ($s->{inset} ? 1 : 0) + ($s->{bands} ? 1 : 0) + ($s->{to} ? 1 : 0) <= 1 && (!$s->{contour} || $s->{bands})
                && ($s->{to} == 2 ? $inside->('shade', $s->{far}) : $s->{far} == 256 && !$s->{across})
                && (!$s->{inset} || $inside->('inset', $s->{inset}));
            # Those at the back are never plain, and the base is striped
            # or rounded.
            $outside{'a plain shape at the back'}++ if $n < 4 && ($style eq 'plain' || $style eq 'inset');
            $outside{'the base'}++ if $n == 0 && $style !~ /\A(?:contour|stripes|rounded)\z/;
            $outside{'middle x'}++ unless $inside->('middle x', $s->{middle_x});
            $outside{'middle y'}++ unless $inside->('middle y', $s->{middle_y});
            $outside{'reach x'}++ unless $inside->('reach x', $s->{reach_x});
            $outside{'reach y'}++ unless $inside->('reach y', $s->{reach_y});
            $outside{times}++ unless $inside->('times', $s->{times_x}) && $inside->('times', $s->{times_y}) && ($s->{times_x} || $s->{times_y});
            $outside{spin}++ unless $inside->('spin', $s->{spin});
            $outside{swells}++ unless $inside->('swells', $s->{swells});
            $outside{depth}++ unless $inside->('depth', $s->{depth});
            for my $name ('middle x', 'reach y', 'depth') {
                (my $key = $name) =~ tr/ /_/;
                $reached{"$name low"}++ if $s->{$key} < $range{$name}[0] + ($range{$name}[1] - $range{$name}[0]) / 20;
                $reached{"$name high"}++ if $s->{$key} > $range{$name}[1] - ($range{$name}[1] - $range{$name}[0]) / 20;
            }
        }
    }
    is_deeply(\%outside, {}, 'for 10,000 seeds every number of a scene is inside its range');
    is(scalar(grep { ($reached{$_} // 0) > 100 } keys %reached), 6, 'and the ranges are reached at both ends');
    is(scalar(grep { $counted{$_} } 14 .. 24), 11, 'a scene has from 14 to 24 shapes, and each count comes up');

    my $near = sub { my ($got, $want) = @_; abs(($got // 0) / $want - 1) <= 0.1 };
    ok($near->($kind{rosette}, 5000), "a rosette for 4 seeds of 8 ($kind{rosette} of 10,000)");
    ok($near->($kind{$_}, 1250), "and $_ for 1 of 8 ($kind{$_})") for 'rectangle', '45-45-90', '60-60-60', '30-60-90';
    is(scalar(grep { abs(($copies{$_} // 0) / ($kind{rosette} / 9) - 1) <= 0.15 } 4 .. 12), 9, 'each rosette from 4 to 12 as often as the others');
    ok($near->($shape{$_}, $shapes_total / 13), "$_ for one shape of thirteen ($shape{$_} of $shapes_total)")
        for qw(disc ring bar polygon petal crescent cross star flower rhombus drop arc pie);
    is(scalar(grep { $near->($sides{$_}, $shapes_total / 6) } 3 .. 8), 6, 'from 3 to 8 sides, points or lobes, each as often as the others');
    ok($near->($rimmed, $shapes_total * 7 / 8), "an outline for seven shapes of eight ($rimmed)");
    ok($near->($style{$_}, $front / 8), "of those in front of the four at the back, one in eight is $_ ($style{$_} of $front)") for qw(inset plain contour glow rounded stripes);
    ok($near->($style{shade}, $front / 4), "and two in eight are shaded from side to side ($style{shade})");
    ok($near->($hollowed, $could_hollow / 4), "a band along its edge for one in four of the kinds that can be one ($hollowed of $could_hollow)");
    ok($near->($clear, $front / 4), "and one in four lets what is behind it through ($clear)");
}

# The six scenes kept as text are made again exactly. A draw moved or
# added inside a stream changes every picture, and this is what says so.
{
    my $n = 0;
    for my $seed (@seeds) {
        $n++;
        my $file = SceneText::file(File::Spec->catdir($here, 'data', 'scenes'), $n);
        open my $fh, '<', $file or die "cannot read $file: $!";
        my $kept = do { local $/; <$fh> };
        close $fh;
        is(SceneText::of(scene(@$seed)), $kept, "the scene kept as text $n is made again exactly");
    }
}

done_testing;
