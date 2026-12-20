#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use RunRecaman;
use Math::Recaman;

eval { require SVG };
plan skip_all => "SVG not installed" if $@;

my $STRIDE = 15;
my $N      = 40;
my @seq    = @Math::Recaman::checks[0..$N-1];

# Every step of the sequence that actually moves becomes an arc
my @steps;
for my $i (1..$#seq) {
  push @steps, { from => $seq[$i-1], to => $seq[$i] } unless $seq[$i-1] == $seq[$i];
}

sub arcs {
  my $svg = shift;
  my @arcs;
  while ($svg =~ m!<path\b([^>]*?)(?:(/)>|>(.*?)</path>)!gs) {
    my ($attrs, $selfclose, $body) = ($1, $2, $3);
    my %a = $attrs =~ m!([\w-]+)="([^"]*)"!g;
    next unless ($a{id} || '') =~ /^arc_/;
    $a{animate} = [ map { +{ m!([\w-]+)="([^"]*)"!g } } ($selfclose ? () : ($body =~ m!<animate\b([^>]*)/>!g)) ];
    push @arcs, \%a;
  }
  return @arcs;
}

# Work out where an arc starts and ends, and whether it is drawn above the line
sub geometry {
  my $d = shift;
  if ($d =~ m!^M ([\d.]+),([\d.]+) A ([\d.]+),([\d.]+) 0 0 ([01]) ([\d.]+),([\d.]+)$!) {
    my ($x1, $y1, $sweep, $x2, $y2) = ($1, $2, $5, $6, $7);
    die "arc does not stay on the line: $d" unless $y1 == $y2;
    # SVG's y axis points down so a clockwise (sweep 1) arc heading right goes over the top
    return ($x1, $x2, ($sweep == 1) == ($x2 > $x1) ? 1 : 0);
  }
  if ($d =~ m!^M ([\d.]+),([\d.]+) C ([\d.]+),([\d.]+) ([\d.]+),([\d.]+) ([\d.]+),([\d.]+)$!) {
    my ($x1, $y, $top, $x2) = ($1, $2, $6, $7);
    return ($x1, $x2, $top < $y ? 1 : 0);
  }
  die "Can't parse arc path '$d'";
}

sub check_sides {
  my ($name, $expect_over, @args) = @_;
  my ($svg, undef, $exit) = run_recaman('-m', 'svg', @args, $N);
  is($exit, 0, "$name: ran ok");
  my @arcs = arcs($svg);
  is(scalar(@arcs), scalar(@steps), "$name: one arc per step");
  my (@bad_ends, @bad_sides);
  for my $i (0..$#steps) {
    my ($x1, $x2, $over) = geometry($arcs[$i]{d});
    my $step = $steps[$i];
    push @bad_ends,  "$step->{from}->$step->{to}"
      unless $x1 == ($step->{from}+1)*$STRIDE && $x2 == ($step->{to}+1)*$STRIDE;
    push @bad_sides, "$step->{from}->$step->{to}"
      unless $over == ($expect_over->($i, $step) ? 1 : 0);
  }
  is_deeply(\@bad_ends,  [], "$name: every arc goes from its origin to its destination");
  is_deeply(\@bad_sides, [], "$name: every arc is on the expected side");
  return @arcs;
}

my $up        = sub { $_[1]{to} > $_[1]{from} };
my $alternate = sub { $_[0] % 2 == 0 };

my @arcs = check_sides('default', $up);
check_sides('over-under',              $up,        '-f', 'side-choice=over-under');
check_sides('backwards alias',         $up,        '-f', 'side-choice=backwards');
check_sides('streamlined over-under',  $up,        '-f', 'arc-style=streamlined');
check_sides('alternate',               $alternate, '-f', 'side-choice=alternate');
check_sides('mod alias',               $alternate, '-f', 'side-choice=mod');
check_sides('streamlined alternate',   $alternate, '-f', 'side-choice=alternate arc-style=streamlined');

# Going down uses the first color (black), going up the second (blue)
my @bad_colors = map { "$steps[$_]{from}->$steps[$_]{to}" }
  grep { $arcs[$_]{stroke} ne ($up->($_, $steps[$_]) ? '#0000FF' : '#000000') } 0..$#steps;
is_deeply(\@bad_colors, [], "arcs are colored by direction");

ok(!(grep { @{$_->{animate}} || exists $_->{pathLength} } @arcs), "plain SVG is not animated");

my (undef, $err, $exit) = run_recaman('-m', 'svg', '-f', 'side-choice=sideways', 10);
isnt($exit, 0, "unknown side-choice is an error");
like($err, qr/Unknown side-choice 'sideways'/, "and says so");

# Animated SVG
sub check_animation {
  my ($name, $dur, $spacing, @args) = @_;
  my ($svg, undef, $exit) = run_recaman('-m', 'svg', '-f', 'animation=animated', @args, $N);
  is($exit, 0, "$name: ran ok");
  my @arcs = arcs($svg);
  is(scalar(@arcs), scalar(@steps), "$name: one arc per step");
  my @bad;
  for my $i (0..$#arcs) {
    my $a    = $arcs[$i];
    my @anim = @{$a->{animate}};
    push @bad, "arc_$i" unless @anim == 1
      && $a->{pathLength} eq '1' && $a->{'stroke-dasharray'} eq '1' && $a->{'stroke-dashoffset'} eq '1'
      && $anim[0]{attributeName} eq 'stroke-dashoffset'
      && $anim[0]{from} eq '1' && $anim[0]{to} eq '0' && $anim[0]{fill} eq 'freeze'
      && $anim[0]{dur} eq "${dur}ms" && $anim[0]{begin} eq ($i*$spacing).'ms';
  }
  is_deeply(\@bad, [], "$name: each arc is drawn in turn from origin to destination");
}

check_animation('default animation', 500, 500);
check_animation('with alternate arcs', 500, 500, '-f', 'side-choice=alternate');
check_animation('duration in ms',    250, 250, '-f', 'duration=250');
check_animation('duration with ms',  250, 250, '-f', 'duration=250ms');
check_animation('duration in s',     750, 750, '-f', 'duration=0.75s');
check_animation('with a pause',      250, 350, '-f', 'duration=250 pause=100');

(undef, $err, $exit) = run_recaman('-m', 'svg', '-f', 'animation=animated duration=fast', 10);
isnt($exit, 0, "invalid duration is an error");
like($err, qr/Invalid duration 'fast'/, "and says so");

done_testing();
