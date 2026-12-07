#!/usr/bin/perl -w 

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 10;

use_ok('SIRTX::Font');

my $font = SIRTX::Font->new;
my $renderer;

isa_ok($font, 'SIRTX::Font');

$font->width(8);
$font->height(16);
$font->bits(1);

pass('Still alive');

$font->make_up_glyphs;

ok(defined($font->glyph_for(0x0020)), 'glyph for space');

$renderer = $font->renderer;
isa_ok($renderer, 'SIRTX::Font::Renderer');
is($renderer->font, $font, 'get font');
ok(!$renderer->proportional, 'get proportional');

my ($width, $height) = $renderer->size_of_text(' ');
is($width,   8, 'width of space');
is($height, 16, 'height of space');

my $img = $renderer->render(' ');
isa_ok($img, 'Image::Magick');

exit 0;
