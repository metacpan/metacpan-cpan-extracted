#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::Recaman qw(recaman recaman_a008336);

eval { require SVG };
plan skip_all => "SVG not installed" if $@;
require Math::Recaman::SVG;

sub render {
  my %opts = @_;
  return Math::Recaman::SVG->render(sequence => \&recaman, target => 20, %opts);
}

sub dies_like {
  my ($code, $re, $name) = @_;
  eval { $code->() };
  like($@, $re, $name);
}

sub svg_size {
  my $svg = shift;
  my ($tag) = $svg =~ m!(<svg\b[^>]*>)!;
  my ($width)  = $tag =~ m!\bwidth="([^"]*)"!;
  my ($height) = $tag =~ m!\bheight="([^"]*)"!;
  return ($width, $height);
}

sub strokes {
  my $svg = shift;
  return map { m!stroke="([^"]*)"! } grep { /id="arc_/ } ($svg =~ m!(<path\b[^>]*>)!g);
}

# Colors
my %colors = (
  'black'             => '#000000',
  'Gold'              => '#FFD700',
  '#ffd700'           => '#ffd700',
  'ffd700'            => '#ffd700',
  '#fA0'              => '#ffAA00',
  'rgb(255, 0, 10)'   => '#ff000a',
);
for my $color (sort keys %colors) {
  is(Math::Recaman::SVG::_color($color, 1), $colors{$color}, "color '$color' is $colors{$color}");
}
is(Math::Recaman::SVG::_color('hsl(0, 50%, 50%)', 0), 'hsl(0, 50%, 50%)', "other CSS colors are passed through");
dies_like(sub { Math::Recaman::SVG::_color('hsl(0, 50%, 50%)', 1) }, qr/Can't make a gradient from the color/,
  "but can't be used for gradients");
dies_like(sub { Math::Recaman::SVG::_color('rgb(256, 0, 0)', 1) }, qr/Can't make a gradient/, "rgb() values must be 0-255");

my @strokes = strokes(render(flags => { 'color-mode' => 'gradient', 'first-color' => '#fff', 'second-color' => 'rgb(0,0,0)' }));
ok(@strokes, "gradient has arcs");
is_deeply([ grep { !/^#[0-9a-f]{6}$/ } @strokes ], [], "gradient with short hex and rgb() colors gives valid colors");

# Times
is(Math::Recaman::SVG::_parse_ms('duration', $_->[0]), $_->[1], "duration '$_->[0]' is $_->[1]ms")
  for (['500', 500], ['250ms', 250], ['0.75s', 750], ['.5s', 500], ['2S', 2000]);
dies_like(sub { render(flags => { animation => 'animated', duration => 0 }) }, qr/Invalid duration '0': it must be more than 0/,
  "a duration of 0 is an error, since browsers would never draw the arcs");
dies_like(sub { render(flags => { animation => 'animated', duration => 'fast' }) }, qr/Invalid duration 'fast'/, "nonsense durations are an error");
like(render(flags => { animation => 'animated', pause => 0 }), qr/dur="500ms"/, "a pause of 0 is fine");

# Flags
dies_like(sub { render(flags => { animate => 1 }) }, qr/Unknown flag 'animate'/, "unknown flags are an error");
dies_like(sub { render(flags => { duration => 100 }) }, qr/'duration' flag only applies with animation=animated/,
  "animation flags are an error when not animating");
dies_like(sub { render(flags => { 'arc-style' => 'wiggly' }) }, qr/Unknown arc-style 'wiggly': use 'semicircle' or 'streamlined'/,
  "unknown arc styles are an error");
dies_like(sub { render(flags => { 'color-mode' => 'rainbow' }) }, qr/Unknown color-mode 'rainbow'/, "unknown color modes are an error");
dies_like(sub { render(flags => { stride => 0 }) }, qr/Invalid stride '0'/, "stride must be more than 0");
dies_like(sub { render(flags => { 'stroke-width' => 'thick' }) }, qr/Invalid stroke-width 'thick'/, "stroke-width must be a number");

# Size
my ($width, $height) = svg_size(render());
# The first 20 numbers go up to 62 and the biggest jump is 62-43=19 (radius 142.5)
is($width,  (62+2)*15,       "width fits the largest number");
is($height, (142.5+15)*2,    "height fits the largest arc");
dies_like(sub { render(flags => { 'max-width' => 100 }) }, qr/would be 960 pixels wide, more than the max-width of 100/,
  "images wider than max-width are refused");
dies_like(sub { Math::Recaman::SVG->render(sequence => \&recaman_a008336, target => 20) }, qr/would have 3695121 dots, more than the max-dots of 100000/,
  "so the A008336 sequence can't make enormous images by default");
dies_like(sub { render(flags => { 'max-dots' => 10 }) }, qr/would have 63 dots, more than the max-dots of 10/,
  "images with more dots than max-dots are refused");

# The A008336 sequence, which uses Math::BigInt when it's installed
SKIP: {
  skip "Math::BigInt not installed", 4 unless $Math::Recaman::USING_BIGINT;
  my $arcs = Math::Recaman::SVG::arcs(\&recaman_a008336, 8);
  is_deeply([ grep { ref $_->{from} || ref $_->{to} } @$arcs ], [], "arcs are plain numbers, not Math::BigInt objects");

  my $svg = Math::Recaman::SVG->render(sequence => \&recaman_a008336, target => 8);
  my ($width, $height) = svg_size($svg);
  # 1, 1, 2, 6, 24, 120, 20, 140: the biggest jump is 140-20=120 (radius 900)
  is($width,  (140+2)*15,  "A008336 SVG has the right width");
  is($height, (900+15)*2,  "A008336 SVG has the right height");

  my @strokes = strokes(Math::Recaman::SVG->render(sequence => \&recaman_a008336, target => 8,
    flags => { 'color-mode' => 'gradient' }));
  is_deeply([ grep { !/^#[0-9a-f]{6}$/ } @strokes ], [], "A008336 gradient gives valid colors");
}

done_testing();
