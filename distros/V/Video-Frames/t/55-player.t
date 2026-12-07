#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use MIME::Base64 ();
use Video::Frames qw(player);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));

# What a terminal says of itself, and the kind it is known to take: a row
# for each clause of the contract, and for each pair that could be confused.
my @rows = (
    [ 'none', 'standard output is not a terminal', terminal => 0, term => 'xterm-kitty', kitty_window_id => 1 ],
    [ 'none', 'not a terminal, whatever is named outright', terminal => 0, forced => 'kitty' ],
    [ 'none', 'named outright as none', terminal => 1, forced => 'none', term_program => 'iTerm.app' ],
    [ 'kitty', 'named outright', terminal => 1, forced => 'kitty', term => 'dumb' ],
    [ 'iterm', 'named outright inside tmux', terminal => 1, forced => 'iterm', tmux => '/tmp/tmux-1/default,1,0' ],
    [ 'sixel', 'named outright', terminal => 1, forced => 'sixel' ],
    [ 'blocks', 'named outright', terminal => 1, forced => 'blocks', no_color => 1 ],
    [ 'blocks256', 'named outright', terminal => 1, forced => 'blocks256', colorterm => 'truecolor' ],
    [ 'characters', 'named outright', terminal => 1, forced => 'characters', term_program => 'iTerm.app' ],
    [ 'iterm', 'a word that is no kind names nothing', terminal => 1, forced => 'pictures', term_program => 'iTerm.app' ],
    [ 'iterm', 'an empty name names nothing', terminal => 1, forced => '', lc_terminal => 'iTerm2' ],
    [ 'iterm', 'iTerm2 by TERM_PROGRAM', terminal => 1, term_program => 'iTerm.app', term => 'xterm-256color' ],
    [ 'iterm', 'WezTerm by TERM_PROGRAM', terminal => 1, term_program => 'WezTerm', term => 'xterm-256color' ],
    [ 'iterm', 'iTerm2 by LC_TERMINAL, over a connection', terminal => 1, lc_terminal => 'iTerm2', term => 'xterm' ],
    [ 'iterm', 'iTerm2 by ITERM_SESSION_ID', terminal => 1, iterm_session_id => 'w0t0p0:1234', term => 'xterm' ],
    [ 'iterm', 'iTerm2 before kitty where both are said', terminal => 1, term_program => 'iTerm.app', kitty_window_id => 3 ],
    [ 'kitty', 'kitty by KITTY_WINDOW_ID', terminal => 1, kitty_window_id => 1, term => 'xterm-256color' ],
    [ 'kitty', 'kitty by TERM', terminal => 1, term => 'xterm-kitty' ],
    [ 'kitty', 'ghostty by TERM', terminal => 1, term => 'xterm-ghostty' ],
    [ 'kitty', 'ghostty by TERM_PROGRAM', terminal => 1, term_program => 'ghostty', term => 'xterm-256color' ],
    [ 'kitty', 'kitty by TERM_PROGRAM', terminal => 1, term_program => 'kitty' ],
    [ 'kitty', 'kitty before the question of sixel', terminal => 1, term => 'xterm-kitty', sixel => 1 ],
    [ 'ask', 'an xterm that has not been asked', terminal => 1, term => 'xterm-256color' ],
    [ 'ask', 'asked even where 24 bit colour is said, since sixel is better', terminal => 1, term => 'xterm', colorterm => 'truecolor' ],
    [ 'sixel', 'a terminal that answered with a 4', terminal => 1, term => 'xterm', sixel => 1 ],
    [ 'sixel', 'sixel before 24 bit colour', terminal => 1, term => 'foot', sixel => 1, colorterm => 'truecolor' ],
    [ 'blocks', 'a terminal that answered without a 4, with 24 bit colour', terminal => 1, term => 'xterm', sixel => 0, colorterm => 'truecolor' ],
    [ 'blocks', 'COLORTERM of 24bit', terminal => 1, term => 'xterm', sixel => 0, colorterm => '24bit' ],
    [ 'blocks', 'a TERM that holds direct', terminal => 1, term => 'xterm-direct', sixel => 0 ],
    [ 'blocks256', 'COLORTERM of some other word', terminal => 1, term => 'xterm', sixel => 0, colorterm => 'yes' ],
    [ 'blocks256', 'anything else', terminal => 1, term => 'xterm-256color', sixel => 0 ],
    [ 'blocks256', 'Terminal of macOS', terminal => 1, term => 'xterm-256color', term_program => 'Apple_Terminal', sixel => 0 ],
    [ 'characters', 'NO_COLOR', terminal => 1, term => 'xterm-256color', sixel => 0, no_color => 1 ],
    [ 'blocks', '24 bit colour before NO_COLOR, in the order of the contract', terminal => 1, term => 'xterm', sixel => 0, colorterm => 'truecolor', no_color => 1 ],
    [ 'characters', 'a TERM of dumb is not asked', terminal => 1, term => 'dumb' ],
    [ 'blocks256', 'no TERM at all is not asked', terminal => 1 ],
    [ 'blocks', 'inside tmux the best is blocks', terminal => 1, tmux => '/tmp/tmux-501/default,99,0', term => 'tmux-256color', colorterm => 'truecolor' ],
    [ 'blocks', 'inside tmux, in iTerm2', terminal => 1, tmux => 'x', term_program => 'iTerm.app', colorterm => 'truecolor' ],
    [ 'blocks256', 'inside tmux with no word of 24 bit colour', terminal => 1, tmux => 'x', kitty_window_id => 1, term => 'screen-256color' ],
    [ 'blocks256', 'screen by TERM alone, never asked', terminal => 1, term => 'screen.xterm-256color' ],
    [ 'blocks256', 'tmux by TERM alone', terminal => 1, term => 'tmux', term_program => 'WezTerm' ],
    [ 'characters', 'inside tmux with NO_COLOR', terminal => 1, tmux => 'x', term => 'tmux-256color', no_color => 1 ],
    [ 'blocks', 'inside tmux, a sixel answer is not looked at', terminal => 1, tmux => 'x', term => 'tmux-direct', sixel => 1 ],
);
is(Video::Frames::_kind_known(@$_[ 2 .. $#$_ ]), $_->[0], "$_->[1]: $_->[0]") for @rows;
cmp_ok(scalar @rows, '>=', 40, scalar(@rows) . ' rows of what a terminal can say');

# A frame brought to a size, a second time: as large as fits with its shape
# kept, in the middle, black round it. A shown pixel covers the rows and
# columns from where it begins to where the next begins, at least one, and
# is their mean, rounded.
sub scaled {
    my ($rgba, $width, $height, $to_width, $to_height) = @_;
    my @in = unpack 'C*', $rgba;
    my ($fit_wide, $fit_high) = $width * $to_height >= $height * $to_width
        ? ($to_width, int($height * $to_width / $width)) : (int($width * $to_height / $height), $to_height);
    $fit_wide ||= 1;
    $fit_high ||= 1;
    my ($left, $top) = (int(($to_width - $fit_wide) / 2), int(($to_height - $fit_high) / 2));
    my @out = (0) x ($to_width * $to_height * 3);
    for my $y (0 .. $fit_high - 1) {
        my ($y0, $y1) = (int($y * $height / $fit_high), int(($y + 1) * $height / $fit_high));
        $y1 = $y0 + 1 if $y1 <= $y0;
        for my $x (0 .. $fit_wide - 1) {
            my ($x0, $x1) = (int($x * $width / $fit_wide), int(($x + 1) * $width / $fit_wide));
            $x1 = $x0 + 1 if $x1 <= $x0;
            my @sum = (0, 0, 0);
            for my $sy ($y0 .. $y1 - 1) {
                for my $sx ($x0 .. $x1 - 1) {
                    $sum[$_] += $in[ ($sy * $width + $sx) * 4 + $_ ] for 0 .. 2;
                }
            }
            my $count = ($x1 - $x0) * ($y1 - $y0);
            $out[ (($top + $y) * $to_width + $left + $x) * 3 + $_ ] = int(($sum[$_] + int($count / 2)) / $count) for 0 .. 2;
        }
    }
    return pack 'C*', @out;
}

for my $case ([ 64, 48, 24, 24, 'larger and wider' ], [ 48, 64, 24, 24, 'larger and taller' ], [ 24, 24, 24, 24, 'equal' ],
              [ 16, 16, 40, 40, 'smaller' ], [ 70, 50, 33, 20, 'of no simple proportion' ], [ 64, 2, 10, 10, 'so wide that it is one row' ]) {
    my ($width, $height, $to_width, $to_height, $what) = @$case;
    my $frame = TestFrames::frame('discs', $width, $height);
    is(Video::Frames::_scaled($frame, $width, $height, $to_width, $to_height), scaled($frame, $width, $height, $to_width, $to_height),
       "a frame $what than what is shown is brought to size as the second making brings it");
}

# The nearest of the 256: the 216 of the cube and the 24 greys, the lower
# number of two as near.
{
    my @steps = (0, 95, 135, 175, 215, 255);
    my @table = map { my $n = $_; $n < 232 ? [ $steps[ ($n - 16) / 36 ], $steps[ ($n - 16) / 6 % 6 ], $steps[ ($n - 16) % 6 ] ] : [ (8 + 10 * ($n - 232)) x 3 ] } 16 .. 255;
    my ($wrong, $state) = (0, 77);
    for my $try (1 .. 600) {
        $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
        my @c = (($state >> 8) % 256, ($state >> 13) % 256, ($state >> 20) % 256);
        @c = ($try, $try, $try) if $try < 256 && $try % 3 == 0;
        my ($best, $least);
        for my $n (0 .. $#table) {
            my $far = 0;
            $far += ($table[$n][$_] - $c[$_]) ** 2 for 0 .. 2;
            ($best, $least) = ($n + 16, $far) if !defined $least || $far < $least;
        }
        $wrong++ if Video::Frames::_nearest256(@c) != $best;
    }
    is($wrong, 0, 'the nearest of the 256 colours is the second making\'s for 600 colours');
}

# Each kind's bytes, read back into pixels. A window of 40 by 13 cells of
# 8 by 16 pixels: a picture is 192 a side, and blocks are 24.
my ($width, $height) = (64, 48);
my $frame = TestFrames::frame('discs', $width, $height);
my @window = (40, 13, 8, 16);

sub shown {
    my ($kind) = @_;
    my ($code, $bytes, $wide, $high) = Video::Frames::_show($kind, $frame, $width, $height, @window);
    is($code, 0, "$kind: the bytes of a frame are made");
    like($bytes, qr/\A\033\[\?2026h/, 'and begin with the mark that holds the screen still');
    like($bytes, qr/\033\[\?2026l\z/, 'and end with the one that lets it go');
    return ($bytes, $wide, $high);
}

{
    my ($bytes, $side) = shown('kitty');
    is($side, 192, 'kitty: a picture is the largest square the window less a row holds');
    my @pieces = $bytes =~ /\033_G([^;]*);([^\033]*)\033\\/g;
    my ($letters, @heads) = ('');
    while (my ($head, $data) = splice @pieces, 0, 2) {
        push @heads, $head;
        $letters .= $data;
        cmp_ok(length $data, '<=', 4096, 'a piece is at most 4,096 letters') if @heads == 1;
    }
    like($heads[0], qr/\Aa=T,f=24,i=1,p=1,q=2,C=1,s=192,v=192,m=1\z/, 'the first piece says what the picture is');
    is_deeply([ @heads[ 1 .. $#heads ] ], [ ('m=1') x (@heads - 2), 'm=0' ], 'and each after it that more comes, but the last');
    is(MIME::Base64::decode_base64($letters), scaled($frame, $width, $height, 192, 192), 'the pixels are exactly the frame brought to size');
    like($bytes, qr/\033\[1;9H\033_G/, 'put in the middle of the window');
}
{
    my ($bytes, $side) = shown('iterm');
    my ($size, $wide, $high, $letters) = $bytes =~ /\033\]1337;File=inline=1;size=(\d+);width=(\d+)px;height=(\d+)px;preserveAspectRatio=0:([A-Za-z0-9+\/=]+)\a/;
    my $png = MIME::Base64::decode_base64($letters // '');
    is_deeply([ $size, $wide, $high ], [ length $png, 192, 192 ], 'iterm: an inline picture of its size, a PNG of the length it says');
    is(substr($png, 0, 8), "\x89PNG\r\n\x1a\n", 'which begins as a PNG does');
    my ($at, %chunk, @order) = (8);
    while ($at < length $png) {
        my ($length, $name) = unpack 'N a4', substr $png, $at, 8;
        push @order, $name;
        $chunk{$name} = substr $png, $at + 8, $length;
        if (eval { require Compress::Raw::Zlib; 1 }) {
            is(unpack('N', substr $png, $at + 8 + $length, 4), Compress::Raw::Zlib::crc32(substr $png, $at + 4, 4 + $length), "its $name has the check that its bytes give");
        }
        $at += 12 + $length;
    }
    is_deeply(\@order, [qw(IHDR IDAT IEND)], 'three chunks');
    is_deeply([ unpack 'N N C5', $chunk{IHDR} ], [ 192, 192, 8, 2, 0, 0, 0 ], 'eight bits of colour, 192 a side');
    # The data is stored and not packed: blocks of a length and its
    # complement, the last marked.
    my ($data, $raw, $last) = (substr($chunk{IDAT}, 2, -4), '', 0);
    is(unpack('n', $chunk{IDAT}), 0x7801, 'a zlib stream');
    while (length $data) {
        my ($final, $length, $not) = unpack 'C v v', $data;
        $last = $final;
        $raw .= substr $data, 5, $length;
        die 'a stored block whose two lengths disagree' if ($length ^ $not) != 0xFFFF;
        $data = substr $data, 5 + $length;
    }
    is($last, 1, 'of stored blocks, the last marked');
    if (eval { require Compress::Raw::Zlib; 1 }) {
        is(unpack('N', substr $chunk{IDAT}, -4), Compress::Raw::Zlib::adler32($raw), 'with the check of what they hold');
    }
    my $rows = join '', map { substr $raw, $_ * (1 + 192 * 3) + 1, 192 * 3 } 0 .. 191;
    is($rows, scaled($frame, $width, $height, 192, 192), 'the pixels are exactly the frame brought to size');
    is(length $raw, 192 * (1 + 192 * 3), 'each row behind a byte of 0');
}
{
    my ($bytes, $side) = shown('sixel');
    my ($head, $body) = $bytes =~ /\033Pq"1;1;(\d+;\d+)((?:#\d+;2;\d+;\d+;\d+)+.*?)\033\\/s;
    is($head, '192;192', 'sixel: a picture of 192 by 192');
    my %colour;
    $colour{$1} = [ $2, $3, $4 ] while $body =~ /#(\d+);2;(\d+);(\d+);(\d+)/g;
    is(scalar keys %colour, 216, 'in 216 colours');
    is_deeply($colour{ 36 * 5 + 6 * 2 + 3 }, [ 100, 40, 60 ], 'six levels of each of red, green and blue, as parts of a hundred');
    $body =~ s/\A(?:#\d+;2;\d+;\d+;\d+)+//;
    my @pixel;
    my $band = 0;
    for my $rows (split /-/, $body) {
        for my $run (split /\$/, $rows) {
            my ($n, $data) = $run =~ /\A#(\d+)(.*)\z/s or next;
            my $x = 0;
            while ($data =~ /\G(?:!(\d+))?([?-~])/g) {
                my ($count, $six) = ($1 // 1, ord($2) - 63);
                for (1 .. $count) {
                    for my $bit (0 .. 5) {
                        $pixel[ ($band * 6 + $bit) * 192 + $x ] = $n if $six & (1 << $bit);
                    }
                    $x++;
                }
            }
        }
        $band++;
    }
    # A second making of the 216 colours: a sample times 80, plus the
    # pattern's number for its place times 255, plus 128, over 4,080.
    my @pattern = ([ 0, 8, 2, 10 ], [ 12, 4, 14, 6 ], [ 3, 11, 1, 9 ], [ 15, 7, 13, 5 ]);
    my @rgb = unpack 'C*', scaled($frame, $width, $height, 192, 192);
    my ($wrong, $unset) = (0, 0);
    for my $y (0 .. 191) {
        for my $x (0 .. 191) {
            my @level = map { my $l = int(($rgb[ ($y * 192 + $x) * 3 + $_ ] * 80 + $pattern[ $y & 3 ][ $x & 3 ] * 255 + 128) / 4080); $l > 5 ? 5 : $l } 0 .. 2;
            my $got = $pixel[ $y * 192 + $x ];
            $unset++ unless defined $got;
            $wrong++ if ($got // -1) != 36 * $level[0] + 6 * $level[1] + $level[2];
        }
    }
    is($unset, 0, 'every pixel of it is given a colour');
    is($wrong, 0, 'and each is the frame brought to size, in its 216 colours by a second making');
}
for my $kind ('blocks', 'blocks256') {
    my ($bytes, $side) = shown($kind);
    is($side, 24, "$kind: a cell is one pixel across and two down, so 12 rows show 24");
    my @rgb = unpack 'C*', scaled($frame, $width, $height, 24, 24);
    my ($wrong, $cells, $rows) = (0, 0, 0);
    my $body = $bytes;
    $body =~ s/\A\033\[\?2026h//;
    for my $row (split /\033\[0m/, $body) {
        my ($at_row, $at_column, $cells_text) = $row =~ /\A\033\[(\d+);(\d+)H(.*)\z/s or next;
        is("$at_row;$at_column", '1;9', 'the first row is put in the middle of the window') if !$rows;
        my (@ink, @ground, $x);
        $x = 0;
        while ($cells_text =~ /\G(?:\033\[(38|48);(2;\d+;\d+;\d+|5;\d+)m)|\G(\xE2\x96\x80)/g) {
            if (defined $3) {
                my $y = 2 * $rows;
                for my $half ([ $y, \@ink ], [ $y + 1, \@ground ]) {
                    my @want = @rgb[ ($half->[0] * 24 + $x) * 3 .. ($half->[0] * 24 + $x) * 3 + 2 ];
                    my @want_said = $kind eq 'blocks' ? (2, @want) : (5, Video::Frames::_nearest256(@want));
                    $wrong++ if "@{ $half->[1] }" ne "@want_said";
                }
                $x++;
                $cells++;
            } else {
                my @said = split /;/, $2;
                $1 == 38 ? (@ink = @said) : (@ground = @said);
            }
        }
        $rows++;
    }
    is($cells, 24 * 12, 'every cell is an upper half block');
    is($wrong, 0, $kind eq 'blocks' ? 'whose ink and ground are exactly the two pixels of the cell' : 'whose ink and ground are the nearest of the 256 to its two pixels');
}
{
    my ($bytes, $side) = shown('characters');
    my @rgb = unpack 'C*', scaled($frame, $width, $height, 24, 24);
    my @ten = split //, ' .:-=+*#%@';
    my ($wrong, $rows) = (0, 0);
    while ($bytes =~ /\033\[(\d+);9H([ .:\-=+*#%@]{24})/g) {
        my @got = split //, $2;
        for my $x (0 .. 23) {
            my @two = map { my $y = 2 * $rows + $_; [ @rgb[ ($y * 24 + $x) * 3 .. ($y * 24 + $x) * 3 + 2 ] ] } 0, 1;
            my $bright = int((2126 * ($two[0][0] + $two[1][0]) + 7152 * ($two[0][1] + $two[1][1]) + 722 * ($two[0][2] + $two[1][2])) / 20000);
            $wrong++ if $got[$x] ne $ten[ int($bright * 10 / 256) ];
        }
        $rows++;
    }
    is($rows, 12, 'characters: twelve rows of twenty-four');
    is($wrong, 0, 'each one of ten by the brightness of its cell, and no colour');
    unlike($bytes, qr/\033\[[34]8/, 'is said');
}

# A window of 80 by 36 cells of 8 by 16 pixels shows a picture 560 a side.
# The two kinds whose terminal brings a picture to size are sent 540.
{
    my @large = (80, 36, 8, 16);
    my ($code, $bytes, $wide, $high, $sent) = Video::Frames::_show('kitty', $frame, $width, $height, @large);
    is_deeply([ $code, $wide, $high, $sent ], [ 0, 560, 560, 540 ], 'kitty: a picture shown 560 a side is sent 540 a side');
    my @pieces = $bytes =~ /\033_G([^;]*);([^\033]*)\033\\/g;
    my ($letters, @heads) = ('');
    while (my ($head, $data) = splice @pieces, 0, 2) {
        push @heads, $head;
        $letters .= $data;
    }
    is($heads[0], 'a=T,f=24,i=1,p=1,q=2,C=1,s=540,v=540,c=70,r=35,m=1', 'with the cells it is to fill, 70 across and 35 down');
    is(MIME::Base64::decode_base64($letters), scaled($frame, $width, $height, 540, 540), 'its pixels are exactly the frame brought to 540');
    like($bytes, qr/\033\[1;6H\033_G/, 'put where the square of 560 begins');

    ($code, $bytes, $wide, $high, $sent) = Video::Frames::_show('iterm', $frame, $width, $height, @large);
    my ($size, $said_wide, $said_high, $png) = $bytes =~ /\033\]1337;File=inline=1;size=(\d+);width=(\d+)px;height=(\d+)px;preserveAspectRatio=0:([A-Za-z0-9+\/=]+)\a/;
    $png = MIME::Base64::decode_base64($png // '');
    is_deeply([ $code, $sent, $said_wide, $said_high, $size ], [ 0, 540, 560, 560, length $png ], 'iterm: a picture said to be 560 a side');
    is_deeply([ unpack 'N N', substr $png, 16, 8 ], [ 540, 540 ], 'whose PNG is 540 a side');

    ($code, $bytes, $wide, $high, $sent) = Video::Frames::_show('sixel', $frame, $width, $height, @large);
    is_deeply([ $code, $wide, $sent ], [ 0, 560, 560 ], 'sixel: a picture shown 560 a side is sent 560 a side');
    like($bytes, qr/"1;1;560;560/, 'and says so');
}

# The bytes depend on the frame, the kind and the size and on nothing else.
is((Video::Frames::_show('blocks', $frame, $width, $height, @window))[1], (Video::Frames::_show('blocks', $frame, $width, $height, @window))[1],
   'the same frame shown twice is the same bytes');
{
    my @small = Video::Frames::_show('kitty', $frame, $width, $height, 400, 200, 10, 20);
    is("@small[ 2, 3 ]", '1080 1080', 'a picture is at most 1080 a side, however large the window');
    is($small[4], 540, 'and a kitty picture is sent at 540 a side at most, for the terminal to bring to size');
    is((Video::Frames::_show('iterm', $frame, $width, $height, 400, 200, 10, 20))[4], 540, 'as an iterm picture is');
    is((Video::Frames::_show('sixel', $frame, $width, $height, 400, 200, 10, 20))[4], 1080, 'a sixel picture is sent at the size it is shown');
    is((Video::Frames::_show('kitty', $frame, $width, $height, @window))[4], 192, 'and a picture of less than 540 a side is sent as it is');
    my @unknown = Video::Frames::_show('sixel', $frame, $width, $height, 80, 24);
    is("@unknown[ 2, 3 ]", '368 368', 'a cell is taken as 8 by 16 where neither the system nor the terminal says');
    my @tiny = Video::Frames::_show('blocks', $frame, $width, $height, 1, 1);
    is("@tiny[ 0, 2, 3 ]", '0 2 2', 'and a window of one cell shows a frame of two pixels');
}

# Keys: q, Escape and Control-C are given back as they are, an answer of
# the terminal's is not a key, and one that has not all come is kept.
is_deeply([ Video::Frames::_keys('q') ], [ ord 'q', '' ], 'q is a key');
is_deeply([ Video::Frames::_keys("\033") ], [ 27, '' ], 'Escape by itself is a key');
is_deeply([ Video::Frames::_keys("\x03") ], [ 3, '' ], 'Control-C is a key');
is_deeply([ Video::Frames::_keys("ab") ], [ ord 'a', ord 'b', '' ], 'two keys are two keys');
is_deeply([ Video::Frames::_keys("\033[?62;4;22c") ], [''], 'the terminal\'s answer of what it is, is no key');
is_deeply([ Video::Frames::_keys("\033[6;16;8tq") ], [ ord 'q', '' ], 'nor is its answer of the size of a cell, and the key after it is');
is_deeply([ Video::Frames::_keys("\033[A\033OP\033]11;rgb:0/0/0\a x") ], [ 32, ord 'x', '' ], 'the codes of an arrow and of a function key, and a longer answer, are no keys');
is_deeply([ Video::Frames::_keys("x\033[?62;4") ], [ ord 'x', "\033[?62;4" ], 'an answer that has not all come is kept for the next reading');
is_deeply([ Video::Frames::_keys('') ], [''], 'nothing is nothing');

# Where there is no terminal there is no player, and not a byte is written.
{
    my $file = File::Spec->catfile(File::Spec->tmpdir, "vidfrm-no-terminal-$$");
    open my $to, '+>', $file or die "cannot write $file: $!";
    is(player(out => fileno $to, rate => 30), undef, 'standard output that is a file: no player');
    is(-s $to, 0, 'and not one byte is written to it');
    close $to;
    unlink $file;
    pipe my $read, my $write or die;
    is(player(out => fileno $write), undef, 'nor where it is a pipe');
    close $write;
    is(scalar <$read>, undef, 'into which nothing was written');
}

done_testing;
