#!/usr/bin/perl -w 

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 40;

use_ok('SIRTX::Font');

my $font = SIRTX::Font->new;
my $data = '';

isa_ok($font, 'SIRTX::Font');

ok(scalar($font->list_attributes) > 3, 'list_attributes returned more than three entries');

{
    my $v;

    $v = eval {$font->width};
    ok(!defined($v) && !!$@, 'width initially unset');
    $v = eval {$font->height};
    ok(!defined($v) && !!$@, 'height initially unset');
    $v = eval {$font->bits};
    ok(!defined($v) && !!$@, 'bits initially unset');
}

$font->width(8);
$font->height(16);
$font->bits(1);

pass('Still alive');

is($font->width,   8, 'width');
is($font->height, 16, 'height');
is($font->bits,    1, 'bits');

$font->set_attribute(baseline       => 10);
$font->set_attribute(hmiddleline    => 7);
$font->set_attribute(vmiddleline    => 3);
$font->set_attribute(weight         => 'normal');
$font->set_attribute(slant          => 'roman');
$font->set_attribute(version_type   => 'devel');
$font->set_attribute(version_major  => 0);
$font->set_attribute(version_minor  => 0);
$font->set_attribute(font_name      => 'Test font');
$font->set_attribute(icontext       => 'U+0054');

is($font->get_attribute('width'),         8, 'attribute width');
is($font->get_attribute('height'),       16, 'attribute height');
is($font->get_attribute('bits'),          1, 'attribute bits');
is($font->get_attribute('weight'),       'normal', 'attribute weight');
is($font->get_attribute('slant'),        'roman', 'attribute slant');
is($font->get_attribute('baseline'),     10, 'attribute baseline');
is($font->get_attribute('hmiddleline'),   7, 'attribute hmiddleline');
is($font->get_attribute('vmiddleline'),   3, 'attribute vmiddleline');
is($font->get_attribute('version_type'), 'devel', 'attribute version_type');
is($font->get_attribute('version_major'), 0, 'attribute version_major');
is($font->get_attribute('version_minor'), 0, 'attribute version_minor');
is($font->get_attribute('icontext'),     ord('T'), 'attribute icontext');

is(scalar($font->codepoints), 0, 'empty font code points is zero');
is(scalar($font->glyphs),     0, 'empty font glyphs is zero');

ok(scalar($font->list_attributes) >= 4, 'list_attributes returns entries');

$font->analyse;
$font->make_up_glyphs;
$font->analyse;

ok(scalar($font->codepoints) > 2, 'made up font has code points');
ok(scalar($font->glyphs)     > 2, 'made up font has glyphs');

ok($font->has_codepoint(0x0020), 'has code point for space');
ok(defined($font->glyph_for(0x0020)), 'glyph for space');
ok(defined($font->glyph_for(0x2588)), 'glyph for full block');
ok(!$font->has_all_codepoints_from('important'), 'not all code points for important are available');
ok(scalar($font->missing_codepoints_from('important')) > 1, 'More than one code point from important is missing');

{
    my $codepoints = $font->codepoints;
    my $glyphs = $font->glyphs;

    $font->gc;

    is(scalar($font->codepoints), $codepoints, 'codepoint count unchanged after gc');
    is(scalar($font->glyphs), $glyphs, 'glyph count unchanged after gc');
}

{
    open(my $fh, '>', \$data);
    $font->write($fh);
    ok(length($data) > 16, 'Write returned data');
    is(substr($data, 0, 8), "\x00\x07SF\x0d\x0a\xc0\x0a", 'Wrote correct magic');
}

{
    my $codepoints = $font->codepoints;
    my $glyphs = $font->glyphs;

    open(my $fh, '<', \$data);
    $font->read($fh);
    $font->gc;
    is(scalar($font->codepoints), $codepoints, 'codepoint count unchanged after re-read');
    is(scalar($font->glyphs), $glyphs, 'glyph count unchanged after re-read');
}

{
    my $codepoints = $font->codepoints;
    my $glyphs = $font->glyphs;
    my $extra = SIRTX::Font->new;

    open(my $fh, '<', \$data);
    $extra->read($fh);
    $extra->gc;
    is(scalar($extra->codepoints), $codepoints, 'codepoint count unchanged after read on fresh font');
    is(scalar($extra->glyphs), $glyphs, 'glyph count unchanged after read on fresh font');
}

exit 0;
