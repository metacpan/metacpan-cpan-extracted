#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::Recaman qw(recaman);

eval { require SVG };
plan skip_all => "SVG not installed" if $@;
require Math::Recaman::SVG;

my $PI     = 4*atan2(1, 1);
my $STRIDE = 15;
my $N      = 40;
my @seq    = recaman($N);
my $max    = (sort { $b <=> $a } @seq)[0];

# Every step of the sequence that actually moves becomes an arc
my @steps;
for my $i (1..$#seq) {
  push @steps, { from => $seq[$i-1], to => $seq[$i] } unless $seq[$i-1] == $seq[$i];
}

sub render {
  my %flags = @_;
  return Math::Recaman::SVG->render(sequence => \&recaman, target => $N, flags => { layout => 'spiral', %flags });
}

sub attrs { my $tag = shift; return { $tag =~ m!([\w-]+)="([^"]*)"!g } }

sub parse {
  my $svg = shift;
  my ($svg_tag) = $svg =~ m!(<svg\b[^>]*>)!;
  my %dots = map { my $a = attrs($_); ($a->{id} =~ /^circle_(\d+)$/)[0] => [ $a->{cx}, $a->{cy} ] } ($svg =~ m!(<circle\b[^>]*>)!g);
  my @arcs = map { attrs($_) } grep { /id="arc_/ } ($svg =~ m!(<path\b[^>]*>)!g);
  my ($guide) = map { attrs($_) } grep { /id="mainline"/ } ($svg =~ m!(<path\b[^>]*>)!g);
  return (attrs($svg_tag), \%dots, \@arcs, $guide);
}

sub near { my ($a, $b) = @_; return abs($a-$b) < 0.02 }

my ($canvas, $dots, $arcs, $guide) = parse(render());

# Dots
is(scalar(keys %$dots), $max+1, "a dot for every number up to the largest");
my ($cx, $cy) = @{ $dots->{0} };
my @misplaced = grep {
  my $r = $STRIDE*sqrt($_); my $a = 2*$PI*sqrt($_);
  !(near($dots->{$_}[0], $cx + $r*cos($a)) && near($dots->{$_}[1], $cy - $r*sin($a)));
} sort { $a <=> $b } keys %$dots;
is_deeply(\@misplaced, [], "every number is sqrt(n) turns around the spiral, stride apart per turn");
my @squares = map { $_*$_ } 1..int(sqrt($max));
is_deeply([ grep { !(near($dots->{$_}[1], $cy) && $dots->{$_}[0] > $cx) } @squares ], [],
  "perfect squares all line up to the right of the centre");
ok($guide && $guide->{d} =~ /^M \Q$cx,$cy\E L /, "the spiral guide line starts at the centre");

# Arcs
is(scalar(@$arcs), scalar(@steps), "one arc per step");
sub arc_geometry {
  my $d = shift;
  if ($d =~ m!^M (\S+),(\S+) A (\S+),(\S+) 0 0 ([01]) (\S+),(\S+)$!) {
    return { x1 => $1, y1 => $2, r => $3, sweep => $5, x2 => $6, y2 => $7 };
  }
  if ($d =~ m!^M (\S+),(\S+) C \S+,\S+ (\S+),(\S+) (\S+),(\S+)$!) {
    my %g = (x1 => $1, y1 => $2, cx => $3, cy => $4, x2 => $5, y2 => $6);
    # Which side of the line from start to end the curve bulges: clockwise (sweep 1) is to the right
    my $cross = ($g{x2}-$g{x1})*($g{cy}-$g{y1}) - ($g{y2}-$g{y1})*($g{cx}-$g{x1});
    $g{sweep} = $cross < 0 ? 1 : 0;
    $g{r}     = sqrt(($g{cx}-($g{x1}+$g{x2})/2)**2 + ($g{cy}-($g{y1}+$g{y2})/2)**2);
    return \%g;
  }
  die "Can't parse arc path '$d'";
}

sub check_arcs {
  my ($name, $expect_sweep, %flags) = @_;
  my ($canvas, $dots, $arcs) = parse(render(%flags));
  my (@bad_ends, @bad_radius, @bad_side, @outside);
  for my $i (0..$#steps) {
    my $g    = arc_geometry($arcs->[$i]{d});
    my $step = $steps[$i];
    my $name = "$step->{from}->$step->{to}";
    my ($from, $to) = ($dots->{$step->{from}}, $dots->{$step->{to}});
    push @bad_ends, $name unless near($g->{x1}, $from->[0]) && near($g->{y1}, $from->[1]) && near($g->{x2}, $to->[0]) && near($g->{y2}, $to->[1]);
    my $half_gap = sqrt(($to->[0]-$from->[0])**2 + ($to->[1]-$from->[1])**2)/2;
    push @bad_radius, $name unless near($g->{r}, $half_gap);
    push @bad_side, $name unless $g->{sweep} == ($expect_sweep->($i, $step) ? 1 : 0);
    my ($mx, $my) = (($g->{x1}+$g->{x2})/2, ($g->{y1}+$g->{y2})/2);
    push @outside, $name if $mx-$half_gap < 0 || $my-$half_gap < 0 || $mx+$half_gap > $canvas->{width} || $my+$half_gap > $canvas->{height};
  }
  is_deeply(\@bad_ends,   [], "$name: every arc goes from its origin's dot to its destination's dot");
  is_deeply(\@bad_radius, [], "$name: every arc reaches half the gap between its ends out from the middle");
  is_deeply(\@bad_side,   [], "$name: every arc curves to the expected side");
  is_deeply(\@outside,    [], "$name: every arc fits on the canvas");
}

# Over-under goes clockwise from every number to the next, which on the number line puts
# arcs going up above it and arcs going down below it; alternate swaps every other arc.
my $over_under = sub { 1 };
my $alternate  = sub { my ($i, $step) = @_; ($i % 2 == 0) xor ($step->{to} < $step->{from}) };
check_arcs('over-under',             $over_under);
check_arcs('alternate',              $alternate,  'side-choice' => 'alternate');
check_arcs('streamlined over-under', $over_under, 'arc-style' => 'streamlined');
check_arcs('streamlined alternate',  $alternate,  'arc-style' => 'streamlined', 'side-choice' => 'alternate');

# Arcs can stick out beyond the spiral, so check they all fit for lots of lengths of sequence
my @misfits;
for my $n (1..120) {
  for my $flags ({}, { 'side-choice' => 'alternate' }, { 'arc-style' => 'streamlined' }, { 'arc-style' => 'streamlined', 'side-choice' => 'alternate' }) {
    my $svg = Math::Recaman::SVG->render(sequence => \&recaman, target => $n, flags => { layout => 'spiral', %$flags });
    my ($canvas, undef, $arcs) = parse($svg);
    for my $arc (@$arcs) {
      my $g = arc_geometry($arc->{d});
      my ($mx, $my) = (($g->{x1}+$g->{x2})/2, ($g->{y1}+$g->{y2})/2);
      push @misfits, "$n terms, $arc->{id}" if $mx-$g->{r} < $STRIDE-0.02 || $my-$g->{r} < $STRIDE-0.02
        || $mx+$g->{r} > $canvas->{width}-$STRIDE+0.02 || $my+$g->{r} > $canvas->{height}-$STRIDE+0.02;
    }
  }
}
is_deeply(\@misfits, [], "arcs fit on the canvas, with a margin of one stride, for 1 to 120 terms, every side choice and arc style");

# Animation
my $svg = render(animation => 'animated', duration => 100);
my @begins = $svg =~ m!<animate\b[^>]*\bbegin="([^"]*)"!g;
is_deeply(\@begins, [ map { ($_*100).'ms' } 0..$#steps ], "spirals can be animated");

# Size limits apply to the height as well as the width
eval { render('max-width' => 200) };
like($@, qr/would be [\d.]+ pixels (wide|high), more than the max-width of 200/, "spirals bigger than max-width are refused");
# 40 terms make a spiral about 350 pixels wide and 398 high
eval { render('max-width' => 370) };
like($@, qr/would be [\d.]+ pixels high, more than the max-width of 370/, "including when only the height is too big");

eval { Math::Recaman::SVG->render(sequence => \&recaman, target => 5, flags => { layout => 'circle' }) };
like($@, qr/Unknown layout 'circle': use 'line' or 'spiral'/, "unknown layouts are an error");
eval { Math::Recaman::SVG->render(sequence => \&recaman, target => 5, flags => { animation => 'yes' }) };
like($@, qr/Unknown animation 'yes': use 'static' or 'animated'/, "unknown animation values are an error");

done_testing();
