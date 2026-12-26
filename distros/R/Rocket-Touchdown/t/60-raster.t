#!perl
use 5.014;
use strict;
use warnings;
use utf8;
use Test::More;

use Rocket::Touchdown::CLI::Raster;

binmode $_, ':encoding(UTF-8)' for \*STDOUT, \*STDERR, map { Test::More->builder->$_ } qw/output failure_output todo_output/;

my $R = 'Rocket::Touchdown::CLI::Raster';

sub raster { return $R->new(columns => 4, rows => 2, @_) }
sub hex_of { return sprintf '%06x', $_[0] }
sub glyph { my ($r, @at) = @_; return chr((($r->cell(@at))[0])) }

sub count_of {
    my ($r, $rgb) = @_;
    return scalar grep { my $y = $_; grep { $r->sample($_, $y) == $rgb } 0 .. $r->width - 1 } 0 .. $r->height - 1;
}

# A terminal, as much as is needed of one: what each place shows, and how it is
# told to.
sub terminal {
    my ($text, $screen) = @_;
    $screen ||= { cells => [], style => [] };
    my ($row, $column, $style) = (0, 0, '');
    while ($text =~ m/\G(?:\e\[(\d+);(\d+)H|\e\[([0-9;]*)m|([^\e]))/gc) {
        if (defined $1)    { ($row, $column) = ($1 - 1, $2 - 1) }
        elsif (defined $3) { $style = $3 }
        else {
            $screen->{cells}[$row][$column] = $4;
            $screen->{style}[$row][ $column++ ] = $style;
        }
    }
    $screen->{left} = length($text) - (pos($text) // 0);
    return $screen;
}

sub shown { return join '', map { join('', @{$_}) . "\n" } @{ $_[0]{cells} } }

subtest 'a raster' => sub {
    my $r = raster(colour => 'none');
    is_deeply([ map { $r->$_ } qw/columns rows width height/ ], [ 4, 2, 16, 16 ], 'has four samples by eight to a character');
    is($r->sample(0, 0), 0, 'and is dark');
    is($r->sample(@{$_}), undef, "with nothing at @{$_}") for [ -1, 0 ], [ 0, -1 ], [ 16, 0 ], [ 0, 16 ];
    is_deeply([ $r->cell(@{$_}) ], [], "and no character at @{$_}") for [ -1, 0 ], [ 0, -1 ], [ 4, 0 ], [ 0, 2 ];
    for my $bad ([ 'columns', 0 ], [ 'columns', 1001 ], [ 'columns', 'x' ], [ 'rows', undef ], [ 'rows', 0 ]) {
        ok(!eval { raster(@{$bad}); 1 }, 'a size is refused');
        like($@, qr/^$bad->[0] is not a number from 1 to 1000 at /, 'and it says why');
    }
    ok(!eval { $R->can('sample')->({}, 0, 0); 1 }, 'something else is not one');
    like($@, qr/^not a Rocket::Touchdown::CLI::Raster/, 'and that is said');
    is($R->CLONE_SKIP, 1, 'it stays in its own thread');
};

subtest 'rectangles' => sub {
    my $r = raster();
    $r->rect(2, 3, 4, 5, 0xff8040);
    is(hex_of($r->sample(2, 3)), 'ff8040', 'from one corner');
    is(hex_of($r->sample(5, 7)), 'ff8040', 'to the other');
    is(hex_of($r->sample($_->[0], $_->[1])), '000000', "and not at @{$_}") for [ 1, 3 ], [ 6, 3 ], [ 2, 2 ], [ 2, 8 ];
    $r->rect(2, 3, 1, 1, 0x0000ff, 0.5);
    is(hex_of($r->sample(2, 3)), '8040a0', 'half seen through');
    $r->rect(8.5, 0, 1, 1, 0xffffff);
    is(hex_of($r->sample(8, 0)), '808080', 'and half a sample is half as much of it');
    is(hex_of($r->sample(9, 0)), '808080', 'on either side');
    $r->rect(0, 0, 16, 16, 0x000000, 1, 0x0000f0);
    cmp_ok($r->sample(0, 15), '>', 0xe0, 'a colour turns into another');
    cmp_ok($r->sample(0, 0), '<', 0x10, 'on the way down');
    $r->rect(0, 0, 16, 16, 0xff0000, 0, 0xff0000, 1);
    cmp_ok($r->sample(0, 0) >> 16, '<', 16, 'and how much of it is seen too');
    cmp_ok($r->sample(0, 15) >> 16, '>', 240, 'likewise');
    my $was = $r->sample(7, 7);
    $r->rect(-50, -50, 20, 20, 0xffffff);
    $r->rect(50, 50, 20, 20, 0xffffff);
    $r->rect(3, 3, 0, 5, 0xffffff);
    is($r->sample(7, 7), $was, 'off the edge, or nothing wide, there is nothing');
    $r->rect(-50, -50, 200, 200, 0x123456);
    is(hex_of($r->sample(15, 15)), '123456', 'and what goes over the edge is drawn to it');
};

subtest 'polygons' => sub {
    my $r = raster();
    $r->poly([ 0, 0, 16, 0, 0, 16 ], 0xffffff);
    is(hex_of($r->sample(2, 2)), 'ffffff', 'inside');
    is(hex_of($r->sample(13, 13)), '000000', 'and outside');
    my $edge = $r->sample(8, 7) & 255;
    ok($edge > 60 && $edge < 200, 'and smooth between');
    $r = raster();
    $r->poly([ 0, 0, 16, 0, 16, 16, 0, 16, 0, 4, 8, 4, 8, 12, 0, 12 ], 0xffffff);
    is(hex_of($r->sample(4, 8)), '000000', 'with a bay in it');
    is(hex_of($r->sample(12, 8)), 'ffffff', 'and not');
    is(hex_of($r->sample(4, 14)), 'ffffff', 'on any side');
    $r->poly([ 0, 0, 16, 0, 16, 16, 0, 16 ], 0xff0000, 1, 0x00ff00, 1, 4, 0, 12, 0);
    is(hex_of($r->sample(1, 8)), 'ff0000', 'one colour before the line the two are along');
    is(hex_of($r->sample(14, 8)), '00ff00', 'the other after');
    is(($r->sample(7, 8) >> 8 & 255) > 90, 1, 'and between them in it');
    $r->poly([ 0, 0, 16, 0, 16, 16, 0, 16 ], 0x0000ff, 1, 0xffffff);
    is(hex_of($r->sample(9, 9)), '0000ff', 'a line no longer than nothing has no other end');
    for my $n (2, 65) {
        ok(!eval { $r->poly([ (1) x (2 * $n) ], 0); 1 }, "$n corners are refused");
        like($@, qr/^a polygon has from 3 to 64 corners, not $n/, 'and it says why');
    }
    my @points = (0, 0, 4, 0, 4, 4);
    $#points = 9;
    ok(eval { $r->poly(\@points, 0x111111); 1 }, 'a corner that is not there is at nothing');
    $r->rect(0, 0, 16, 16, 0x404040);
    $r->rect(0, 0, 16, 16, 0x000000, 2);
    is($r->sample(9, 9), 0, 'more than all of it is all of it');
    $r->rect(0, 0, 16, 16, 0x0000ff);
    $r->poly([ 0, 20, 30, 20, 30, 40 ], 0xffffff);
    $r->poly([ 0, -20, 30, -20, 30, -4 ], 0xffffff);
    $r->poly([ 20, 0, 30, 0, 30, 4 ], 0xffffff);
    $r->poly([ -20, 0, -30, 0, -30, 4 ], 0xffffff);
    is(hex_of($r->sample(9, 9)), '0000ff', 'and wherever else is nowhere');
};

subtest 'lines' => sub {
    my $r = raster();
    $r->line(0, 8, 16, 8, 2, 0xffffff);
    is(hex_of($r->sample(8, $_)), 'ffffff', 'as wide as they are asked to be') for 7, 8;
    is(hex_of($r->sample(8, 9)), '000000', 'and no wider');
    $r->line(4, 4, 4, 4, 3, 0xff0000);
    is(hex_of($r->sample(4, 4)), '000000', 'a line to where it began is none');
    $r->line(0, 2.5, 16, 2.5, 1, 0xff0000, 1, 0x0000ff);
    ok(($r->sample(1, 2) >> 16) > 200 && ($r->sample(14, 2) & 255) > 200, 'and one may change colour');
};

subtest 'light' => sub {
    my $r = raster();
    $r->rect(0, 0, 16, 16, 0x101010);
    $r->glow(8, 8, 5, 5, 0xff0000, 1);
    is(hex_of($r->sample(0, 0)), '101010', 'none beyond it');
    cmp_ok($r->sample(8, 8) >> 16, '>', 230, 'most in the middle');
    cmp_ok($r->sample(11, 8) >> 16, '<', $r->sample(9, 8) >> 16, 'and less on the way out');
    is($r->sample(8, 8) & 0xffff, 0x1010, 'added to what is there');
    $r->glow(8, 8, 30, 30, 0xffffff, 9);
    is(hex_of($r->sample(8, 8)), 'ffffff', 'and no more than there can be');
    $r->glow(-40, -40, 5, 5, 0xffffff, 1);
    $r->glow(60, 60, 5, 5, 0xffffff, 1);

    $r = raster();
    $r->jet(8, 0, 8, 16, 3, 5, 0xffffff, 0xff0000, 1);
    my ($near, $far) = ($r->sample(8, 3), $r->sample(8, 12));
    cmp_ok($near & 255, '>', $far & 255, 'a jet turns from one colour to another');
    cmp_ok($near >> 16, '>', $far >> 16, 'and fades');
    is(hex_of($r->sample(0, 3)), '000000', 'with an edge');
    my $was = join ' ', map { $r->sample($_, 5) } 0 .. 15;
    $r->jet(4, 4, 4, 4, 3, 5, 0xffffff, 0xff0000, 1);
    is(join(' ', map { $r->sample($_, 5) } 0 .. 15), $was, 'one that goes nowhere is none');
    $r->jet(20, 30, 12, 12, 5, 3, 0x0000ff, 0x0000ff, 1);
    cmp_ok($r->sample(14, 15) & 255, '>', 0, 'in any direction');
    $r->jet(-20, -30, -12, -22, 5, 3, 0x0000ff, 0x0000ff, 1);
};

subtest 'numbers that are not' => sub {
    my $r = raster();
    my ($much, $none) = (9**9**9, -sin 9**9**9);
    for my $n ($much, -$much, $none, 1e30, -1e30) {
        $r->rect($n, 1, $n, 4, 0xff0000);
        $r->poly([ $n, 1, 3, $n, 7, 7 ], 0xff0000);
        $r->line($n, 1, 3, $n, 2, 0xff0000);
        $r->glow($n, 1, 3, $n, 0xff0000, 1);
        $r->jet($n, 1, 3, $n, 7, 7, 0xff0000, 0, 1);
        $r->dots($n, 1, 3, $n, 0xff0000, 1, 2, 2);
    }
    ok(length $r->changes, 'are nowhere, and no trouble');
};

subtest 'dots' => sub {
    my $r = raster();
    $r->dot(0, 0, 0xff0000);
    $r->dot(3, 7, 0x00ff00);
    my ($glyph, $ink, $ground) = $r->cell(0, 0);
    is(chr $glyph, "\x{2881}", 'are braille');
    is(hex_of($ink), '00ff00', 'of one colour, the last');
    is(hex_of($ground), '000000', 'on what is under them');
    $r->dot(@{$_}, 0xffffff) for [ -1, 0 ], [ 0, -1 ], [ 16, 0 ], [ 0, 16 ], [ 9**9**9, 0 ];
    $r->rect(8, 0, 8, 8, 0x0000ff);
    $r->dot(8, 0, 0xff0000, 0.75);
    is(hex_of(($r->cell(2, 0))[1]), 'bf0040', 'seen through');
    cmp_ok(abs($r->dots(0, 12, 16, 12, 0xffffff) - 16), '<', 1e-4, 'a line of them, as long as it is');
    is(glyph($r, 1, 1), "\x{2824}", 'with no gaps');
    $r = raster();
    my $at = $r->dots(0, 0, 16, 0, 0xffffff, 1, 2, 4);
    is(join('', map { glyph($r, $_, 0) } 0 .. 3), "⠁⠈ ⠁", 'or with');
    cmp_ok($r->dots(0, 0, 0, 16, 0xffffff, 1, 2, 4, $at), '>', 0, 'going on from where another ended');
    cmp_ok($r->dots(0, 0, 1e6, 0, 0xffffff), '>', 0, 'and one far too long ends');
    $r = raster();
    $r->dots(0, 4, 16, 4, 0xffffff);
    $r->rect(0, 0, 4, 8, 0x333333);
    $r->rect(4, 0, 4, 8, 0x333333, 0.5);
    $r->glow(10, 4, 3, 9, 0x333333, 1);
    is(glyph($r, 0, 0), ' ', 'what is solid hides them');
    is(glyph($r, 1, 0), "\x{2824}", 'what is not does not');
    unlike(glyph($r, 2, 0), qr/[\x{2800}-\x{28ff}]/, 'and light does when there is enough of it');
};

subtest 'the nearest block' => sub {
    for my $case ([ '▂', 0, 6, 4, 2 ], [ '▄', 0, 4, 4, 4 ], [ '▆', 0, 2, 4, 6 ], [ '▎', 0, 0, 1, 8 ], [ '▌', 0, 0, 2, 8 ], [ '▊', 0, 0, 3, 8 ],
                  [ '▘', 0, 0, 2, 4 ], [ '▗', 2, 4, 2, 4 ], [ '▇', 0, 1, 4, 7 ], [ '▁', 0, 7, 4, 1 ]) {
        my ($is, @rect) = @{$case};
        my $r = raster();
        $r->rect(0, 0, 4, 8, 0x102030);
        $r->rect(@rect, 0xe0d0c0);
        my ($glyph, $ink, $ground) = $r->cell(0, 0);
        is(chr $glyph, $is, "$is is itself");
        is_deeply([ sort map { hex_of($_) } $ink, $ground ], [qw/102030 e0d0c0/], 'in its two colours');
    }
    my $r = raster();
    $r->rect(0, 0, 2, 3, 0xffffff);
    isnt(glyph($r, 0, 0), "\x{1fb00}", 'a sixth is not used when it was not said there are any');
    $r = raster(fine => 1);
    $r->rect(0, 0, 2, 3, 0xffffff);
    is(glyph($r, 0, 0), "\x{1fb00}", 'and is when it was');
    $r->rect(4, 3, 2, 2, 0xffffff);
    is(glyph($r, 1, 0), "\x{1fb03}", 'the left of the middle');
    $r->rect(8, 0, 2, 8, 0xffffff);
    is(glyph($r, 2, 0), '▌', 'a half is a half');
    $r->rect(14, 0, 2, 3, 0xffffff);
    $r->rect(12, 3, 2, 5, 0xffffff);
    is(glyph($r, 3, 0), "\x{1fb14}", 'which Unicode does not count again among the sixths');
    is(glyph($r, 0, 1), ' ', 'what is flat is a space');
    $r->rect(0, 8, 4, 4, 0x010101);
    is(glyph($r, 0, 1), ' ', 'and what is nearly');
    $r->rect(4, 8, 4, 4, 0xffffff);
    $r->dot(4, 15, 0xffffff, 0.2);
    is(glyph($r, 1, 1), '▄', 'an edge is worth more than a faint dot');
    $r->dot(4, 15, 0xffffff, 0.9);
    is(glyph($r, 1, 1), "\x{2840}", 'and less than a bright one');
    $r->rect(8, 8, 4, 4, 0x060606);
    $r->dot(8, 15, 0xffffff, 0.2);
    is(glyph($r, 2, 1), "\x{2840}", 'which a faint edge is not');
};

subtest 'characters' => sub {
    my $r = raster();
    $r->rect(0, 0, 16, 8, 0x334455);
    $r->text(-1, 0, 'abé', 0xffffff, -1, 1);
    my ($glyph, $ink, $ground, $bold) = $r->cell(0, 0);
    is_deeply([ chr $glyph, hex_of($ink), hex_of($ground), $bold ], [ 'b', 'ffffff', '334455', 1 ], 'on what is under them');
    is(glyph($r, 1, 0), 'é', 'of any kind');
    $r->text(3, 1, 'xyz', 0xffffff, 0x00ff00);
    is(hex_of(($r->cell(3, 1))[2]), '00ff00', 'or on a colour');
    $r->text(0, $_, 'no', 0xffffff) for -1, 2;
    $r->text(4, 0, 'no', 0xffffff);
    is(glyph($r, 0, 1), ' ', 'those off it are nowhere');
    $r->text(0, 1, '', 0xffffff);
    my $plain = raster(ascii => 1);
    $plain->text(0, 0, "aé~\x{7f}", 0xffffff);
    is(join('', map { glyph($plain, $_, 0) } 0 .. 3), 'a?~?', 'and on a plain terminal only what it has');
};

subtest 'kept to a part' => sub {
    my $r = raster();
    $r->clip(4, 4, 4, 4);
    $r->rect(0, 0, 16, 16, 0xffffff);
    $r->dots(0, 0, 16, 16, 0xffffff);
    is(hex_of($r->sample(4, 4)), 'ffffff', 'inside it');
    is(hex_of($r->sample(8, 8)), '000000', 'and not');
    $r->clip(-5, -5, 100, 100);
    $r->rect(0, 0, 1, 1, 0xff0000);
    $r->rect(15, 15, 1, 1, 0xff0000);
    is(hex_of($r->sample(0, 0)) . hex_of($r->sample(15, 15)), 'ff0000ff0000', 'a part bigger than it is all of it');
    for my $none ([ 20, 0, 4, 4 ], [ 0, 20, 4, 4 ], [ 4, 4, -9, 4 ], [ 4, 4, 4, 0 ]) {
        $r->clip(@{$none});
        $r->rect(0, 0, 16, 16, 0x0000ff);
        $r->glow(8, 8, 9, 9, 0x0000ff, 1);
        $r->dot(5, 5, 0x0000ff);
    }
    is(count_of($r, 0x0000ff), 0, 'and a part that is nothing has nothing drawn on it');
    $r->clip;
    $r->rect(0, 0, 16, 16, 0x00ff00);
    is(hex_of($r->sample(9, 1)), '00ff00', 'and so is none');
};

subtest 'kept for later' => sub {
    my $r = raster();
    $r->rect(0, 0, 16, 16, 0x123456);
    $r->text(0, 0, 'x', 0xffffff);
    $r->keep;
    $r->rect(0, 0, 16, 16, 0);
    $r->text(0, 0, 'y', 0xffffff);
    $r->back;
    is(hex_of($r->sample(3, 3)), '123456', 'the samples');
    is(glyph($r, 0, 0), 'x', 'and the characters');
};

subtest 'what is written' => sub {
    my $r = raster(fine => 1);
    $r->rect(0, 0, 16, 16, 0x102040, 1, 0xff8040);
    $r->text(1, 0, 'hi', 0xffffff, -1, 1);
    $r->dots(0, 12, 16, 14, 0x00ff00);
    my $first = $r->changes;
    my $screen = terminal($first);
    is($screen->{left}, 0, 'is all understood');
    is(shown($screen), $r->lines, 'and shows what there is');
    like($first, qr/\e\[0;1;38;2;255;255;255;48;2;\d+;\d+;\d+mhi/, 'colours as they are');
    like($first, qr/\e\[0m\z/, 'and put back');
    is($r->changes, '', 'and then there is nothing to write');
    $r->rect(0, 0, 1, 1, 0x112241, 0.1);
    is($r->changes, '', 'nor for what cannot be seen');
    $r->rect(8, 8, 4, 8, 0xff00ff);
    my $next = $r->changes;
    like($next, qr/\A\e\[2;3H/, 'a change is written where it is');
    cmp_ok(length $next, '<', 60, 'and nothing else');
    is(shown(terminal($next, $screen)), $r->lines, 'and adds up');
    for my $i (1 .. 40) {
        $r->glow($i * 7 % 16, $i * 5 % 16, 4, 4, 0x204060 * ($i % 3), 0.8);
        $r->line($i % 16, 0, 16 - $i % 16, 16, 2, 0x0101ff * ($i % 5), 0.7);
        terminal($r->changes, $screen);
    }
    is(shown($screen), $r->lines, 'however many there are');
    $r->text(0, 0, "\x{e9}", 0xffffff);
    my $plainly = $r->changes;
    like($plainly, qr/\x{e9}/, 'a letter beyond ASCII');
    $r->text(0, 0, "\x{e9}", 0xffffff, -1, 1);
    like($r->changes, qr/\e\[0;1;[0-9;]+m\x{e9}/, 'and again when it is only bolder');
    my $cell = 0;
    terminal($plainly, $screen);
    for my $row (0, 1) {
        for my $column (0 .. 3) {
            my @is = $screen->{style}[$row][$column] =~ m/38;2;(\d+);(\d+);(\d+);48;2;(\d+);(\d+);(\d+)/;
            my (undef, $ink, $ground) = $r->cell($column, $row);
            my @want = map { ($_ >> 16, $_ >> 8 & 255, $_ & 255) } $ink, $ground;
            $cell++ if !grep { abs($is[$_] - $want[$_]) > 3 } 0 .. 5;
        }
    }
    is($cell, 8, 'to the colour, or so near that nobody could tell');
};

subtest 'in 256 colours' => sub {
    my $r = raster(depth => 8);
    $r->rect(0, 0, 4, 16, 0xff0000);
    $r->rect(4, 0, 4, 16, 0x808080);
    $r->rect(8, 0, 4, 16, 0xffffff);
    $r->rect(12, 0, 4, 8, 0x5f87af);
    is_deeply([ map { ($r->cell($_, 0))[2] } 0 .. 3 ], [ 196, 244, 231, 67 ], 'the nearest of them');
    is_deeply([ map { my $p = raster(depth => 8); $p->rect(0, 0, 4, 8, $_); ($p->cell(0, 0))[2] } 0x000000, 0x040404, 0xfafafa, 0xeeeeee, 0x0a0a0a ],
        [ 16, 16, 231, 255, 232 ], 'and of the greys');
    like($r->changes, qr/\e\[0;38;5;196;48;5;196m /, 'written as they are');
    $r->rect(0, 0, 4, 8, 0xfe0101);
    is($r->changes, '', 'a colour that is the same one is not written again');
    $r->rect(0, 0, 4, 8, 0x00ff00);
    like($r->changes, qr/48;5;46m/, 'and one that is not, is');
};

subtest 'without colour' => sub {
    my $r = raster(depth => 0);
    $r->rect(0, 0, 4, 8, 0xffffff);
    $r->rect(4, 0, 4, 8, 0x808080);
    $r->dot(8, 0, 0xffffff);
    $r->text(3, 0, 'a', 0xff0000, -1, 1);
    my @cell = map { glyph($r, $_, 0) } 0 .. 3;
    is($cell[0], "\x{28ff}", 'bright is all the dots');
    like($cell[1], qr/[\x{2801}-\x{28fe}]/, 'half bright is some');
    is($cell[2], "\x{2801}", 'and a dot is a dot');
    is($cell[3], 'a', 'and a character a character');
    is($r->changes, "\e[1;1H" . join('', @cell) . "\e[2;1H    ", 'with nothing about colour');
};

subtest 'in ASCII' => sub {
    my $r = raster(depth => 0, ascii => 1);
    $r->rect(0, 0, 4, 8, 0xffffff);
    $r->rect(4, 0, 4, 8, 0x808080);
    $r->dot(8, 0, 0xffffff);
    $r->dot(12, 7, 0xffffff);
    $r->dot(0, 8, 0xffffff);
    $r->dot(0, 15, 0xffffff);
    is($r->lines, "\@+'.\n:   \n", 'how bright, and where a dot lies');
    my $colour = raster(ascii => 1);
    $colour->rect(0, 0, 4, 4, 0xffffff);
    $colour->dot(4, 0, 0xff0000);
    is(join('', map { glyph($colour, $_, 0) } 0, 1), " '", 'with colours they are what says');
    is(hex_of(($colour->cell(0, 0))[2]), '808080', 'one to a character');
    is(hex_of(($colour->cell(1, 0))[1]), 'ff0000', 'and one to a dot');
    unlike($colour->changes, qr/[^\x00-\x7f]/, 'and nothing beyond ASCII');
};

done_testing;
