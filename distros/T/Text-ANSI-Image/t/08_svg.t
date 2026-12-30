use strict;
use warnings;
use Test::More 0.98;
use File::Temp qw(tempdir);

use lib 't/lib';
use Images;

use Text::ANSI::Image;

my $dir = tempdir(CLEANUP => 1);
my $ns  = 'xmlns="http://www.w3.org/2000/svg"';

sub svg {
    my($name, $text) = @_;
    Images::write_file("$dir/$name", $text);
    "$dir/$name";
}

# info: the size, by the attributes or the viewBox
{
    my $size = sub { [ Text::ANSI::Image->info(svg('s.svg', shift)) ] };
    for ([ qq(<svg $ns width="64" height="34"/>), 64, 34, 'width and height' ],
	 [ qq(<svg $ns width='64px' height='34px'></svg>), 64, 34, 'px, single quotes' ],
	 [ qq(<svg $ns width="1in" height="72pt"/>), 96, 96, 'in and pt' ],
	 [ qq(<svg $ns width="25.4mm" height="2.54cm"/>), 96, 96, 'mm and cm' ],
	 [ qq(<svg $ns viewBox="0 0 30.5 20"/>), 31, 20, 'viewBox alone' ],
	 [ qq(<svg $ns width="100%" height="100%" viewBox="0,0,30,20"/>), 30, 20, 'a percentage: viewBox' ],
	 [ qq(<svg $ns width="60" viewBox="0 0 30 20"/>), 60, 40, 'width and viewBox' ],
	 [ qq(<svg $ns height="40" viewBox="0 0 30 20"/>), 60, 40, 'height and viewBox' ],
	 [ qq(<svg $ns data-width="9" stroke-width="3" width="64" height="34"/>), 64, 34, 'other names with width' ],
	 [ qq(<svg $ns\n  aria-label="a > b"\n  width="64"\n  height="34">\n<rect width="1" height="1"/></svg>), 64, 34, 'lines, and > in a value' ],
	 [ qq(\xef\xbb\xbf<?xml version="1.0"?>\n<!-- <svg width="1" height="1"> -->\n<!DOCTYPE svg PUBLIC "a" "b" [\n<!ENTITY x "y">\n]>\n<svg $ns width="64" height="34"/>),
	   64, 34, 'BOM, declaration, comment and DOCTYPE' ],
	 [ qq(<svg:svg xmlns:svg="http://www.w3.org/2000/svg" width="64" height="34"/>), 64, 34, 'a prefix' ],
	) {
	my($text, $w, $h, $name) = @$_;
	is_deeply($size->($text), [ $w, $h, 'svg' ], "info: $name");
    }
    is_deeply($size->(qq(<svg $ns/>)), [], 'info: no size');
    is_deeply($size->(qq(<svg $ns width="0" height="10"/>)), [], 'info: no width');
    is_deeply($size->(qq(<html><svg $ns width="1" height="1"/></html>)), [], 'info: HTML with an SVG');
    is_deeply($size->(qq(<svgx width="1" height="1"/>)), [], 'info: another element');
    is_deeply($size->("<svg $ns" . " " x 40000 . q(width="64" height="34"/>)), [ 64, 34, "svg" ], "info: a long tag");
    is_deeply($size->('<svg width="1" ' . 'a ' x 40000), [], 'info: a tag which does not end');
}

my $file = svg('a.svg', qq(<svg $ns width="32" height="34"><rect width="32" height="34" fill="#f00"/></svg>));
sub kitty { Text::ANSI::Image->new(method => 'kitty', term => '80x24:8x17', tty => "$dir/tty", @_) }

# a command which cannot be run, or does not end
{
    local $Text::ANSI::Image::RSVG = 'no-such-rsvg-convert';
    is_deeply([ kitty()->rows($file) ], [], 'not shown without rsvg-convert');
    is_deeply([ kitty(inline => 'rows')->rows($file) ], [], 'nor with rows');
}
{
    my $stub = "$dir/slow-rsvg";
    Images::write_file($stub, "#!/bin/sh\nexec sleep 30\n");
    chmod 0755, $stub;
    local $ENV{PATH} = "$dir:$ENV{PATH}";
    local $Text::ANSI::Image::RSVG = 'slow-rsvg';
    local $Text::ANSI::Image::RSVG_LIMIT = 1;
    my $start = time;
    is_deeply([ kitty()->rows($file) ], [], 'given up when it does not end');
    cmp_ok(time - $start, '<', 15, 'after the limit');
}
is_deeply([ kitty(types => [ 'png' ])->rows($file) ], [], 'not shown without svg in types');

SKIP: {
    skip 'no rsvg-convert', 11 unless Text::ANSI::Image::which($Text::ANSI::Image::RSVG);
    my $img = kitty();
    is(scalar(my @rows = $img->rows($file)), 2, 'the rows of an SVG');
    is(scalar(() = $rows[0] =~ /\x{10EEEE}/g), 4, 'and its columns');
    my $png = $img->png($file, 32, 'svg', 64);
    is_deeply([ Text::ANSI::Image->info($png) ], [ 64, 68, 'png' ], 'drawn as wide as asked, larger than its size');
    $img->flush;
    cmp_ok(-s "$dir/tty", '>', 0, 'sent by flush');

    mkdir "$dir/cache";
    for my $how (qw(file data rows)) {
	my @r = kitty(inline => $how, cache => "$dir/cache")->rows($file);
	is(scalar(grep { /\x{10EEEE}/ } @r), 2, "inline=$how");
    }

  SKIP: {
	skip 'no command for the pixels', 4
	    unless -x $Text::ANSI::Image::SIPS or Text::ANSI::Image::which('magick');
	is_deeply([ @{$img->pixels($file)}[0, 1] ], [ 32, 34 ], 'pixels: the size');
	# a file in the directory is taken; not one above it
	mkdir "$dir/sub";
	my $ref = sub {
	    my($name, $path) = @_;
	    svg($name, qq(<svg $ns xmlns:xlink="http://www.w3.org/1999/xlink" width="4" height="4">)
		     . qq(<image width="4" height="4" xlink:href="$path"/></svg>));
	};
	my $red = $img->png($file, 32, 'svg', 32);
	Images::write_file("$dir/red.png", Text::ANSI::Image::slurp($red));
	my $drawn = sub { $img->pixels(shift)->[2] =~ /\xff/ ? 1 : 0 };
	is($drawn->($ref->('same.svg', 'red.png')), 1, 'an image in the directory of the SVG');
	is($drawn->($ref->('sub/up.svg', '../red.png')), 0, 'not one above it');
	is($drawn->($ref->('sub/abs.svg', "file://$dir/red.png")), 0, 'nor by its full path');
    }
}

done_testing;
