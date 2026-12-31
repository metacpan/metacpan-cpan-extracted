use strict;
use warnings;
use Test::More 0.98;

use lib 't/lib';
use Images;
use Text::ANSI::Image;

# The pixels of an image which a cell takes: 8x17 by default, or
# TERM_CELLSIZE, never those of the screen which the tty tells (twice as
# many on a Retina display, and more with a larger font), so that an
# image takes the same cells on any display and with any font

{
    local $ENV{TERM_CELLSIZE};
    my $img = Text::ANSI::Image->new(method => 'kitty', term => '100x30');
    is_deeply([ $img->cells(640, 340) ], [ 80, 20 ], 'cells: 8x17 by default');
}

sub term { [ Text::ANSI::Image->terminal(shift) ] }

{
    local $ENV{TERM_CELLSIZE} = '8x17';
    is_deeply(term('100x30'), [ 100, 30, 8, 17 ], 'TERM_CELLSIZE: the size of a cell');
    is_deeply(term('80x24:16x34'), [ 80, 24, 16, 34 ], 'the size given in term is taken over it');
    my $img = Text::ANSI::Image->new(method => 'kitty', term => '100x30');
    is_deeply([ $img->cells(640, 340) ], [ 80, 20 ], 'cells: by its size');
    $img = Text::ANSI::Image->new(method => 'kitty', term => '100x30:16x34');
    is_deeply([ $img->cells(640, 340) ], [ 40, 10 ], 'cells: by the size of term');
}
{
    local $ENV{TERM_CELLSIZE} = '8x17.5';
    is_deeply(term('100x30'), [ 100, 30, 8, 17.5 ], 'TERM_CELLSIZE: in fractions, as iTerm2 tells');
}
for my $wrong ('large', '8', '0x17', '8x17x2') {
    local $ENV{TERM_CELLSIZE} = $wrong;
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };
    is_deeply(term('100x30'), [ 100, 30, 0, 0 ], "TERM_CELLSIZE=$wrong: not taken");
    like($warn[0] // '', qr/WxH expected for TERM_CELLSIZE/, "TERM_CELLSIZE=$wrong: warned");
}
{
    local $ENV{TERM_CELLSIZE} = '';
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };
    is_deeply(term('100x30'), [ 100, 30, 0, 0 ], 'TERM_CELLSIZE empty: none');
    is(scalar @warn, 0, 'TERM_CELLSIZE empty: no warning');
}

# size: the size of the image, as the width and height of an
# HTML <img>, in pixels of CSS, so that an image of 640 pixels given
# 320 takes half the cells
{
    use File::Temp qw(tempdir);
    my $dir = tempdir(CLEANUP => 1);
    my $file = png("$dir/a.png", 640, 320);
    my $img = Text::ANSI::Image->new(method => 'kitty', term => '200x60:16x34');
    my $n = sub { my @r = $img->rows($file, @_); (scalar(() = $r[0] =~ /\x{10EEEE}/g), scalar @r) };
    is_deeply([ $n->() ], [ 40, 10 ], 'no size: the pixels of the image');
    is_deeply([ $n->(size => [ 320 ]) ], [ 20, 5 ], 'size: the width given, the height by the ratio');
    is_deeply([ $n->(size => [ undef, 160 ]) ], [ 20, 5 ], 'size: the height alone');
    is_deeply([ $n->(size => [ 320, 320 ]) ], [ 20, 10 ], 'size: both');
    is_deeply([ $n->(size => [ 4000 ]) ], [ 200, 48 ], 'size: not wider than the terminal');
}

# TERM_SCREEN_CELL: the pixels of the screen in a cell, where the tty
# does not tell them, as in a container; not the size of an image
{
    no warnings "redefine";
    my @tty = (100, 30, 0, 0);
    local *Text::ANSI::Image::tty_size = sub { @tty };
    my $new = sub { Text::ANSI::Image->new(method => "kitty", @_) };
    is_deeply([ $new->()->screen_cell ], [], "screen_cell: not told");
    local $ENV{TERM_SCREEN_CELL} = "16x34.5";
    is_deeply([ $new->()->screen_cell ], [ 16, 34.5 ], "TERM_SCREEN_CELL: taken when the tty does not tell");
    is_deeply([ $new->()->cells(640, 340) ], [ 80, 20 ], "... an image takes the same cells");
    is_deeply([ $new->(term => "100x30")->screen_cell ], [], "... not with term");
    @tty = (100, 30, 14, 30);
    is_deeply([ $new->()->screen_cell ], [ 14, 30 ], "... the tty is taken over it");
    @tty = (100, 30, 0, 0);
    $ENV{TERM_SCREEN_CELL} = "large";
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };
    is_deeply([ $new->()->screen_cell ], [], "a wrong one is not taken");
    like($warn[0] // "", qr/WxH expected for TERM_SCREEN_CELL/, "... and warned");
}

done_testing;
