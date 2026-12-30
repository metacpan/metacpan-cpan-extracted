use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use open IO => ':utf8', ':std';

use App::ansicolumn::Border;

# The styles are made from a few pictures: the lines of each are told
# here, as top, bottom, and the three rows of left, center and right.

my $new = App::ansicolumn::Border->new;

sub lines {
    my $s = shift;
    join '|', (map { $_ // '' } @$s{qw(top bottom)}), map {
	my $e = $_;
	my @r = ref $e ? @$e : $e // '';
	join '/', map { $r[$_ % @r] } 0 .. 2;
    } @$s{qw(left center right)};
}

my %expect = map { chomp; split /:/, $_, 2 } <DATA>;
is_deeply [ $new->styles ], [ sort keys %expect ], 'the names of the styles';
is lines($new->{$_}), $expect{$_}, $_ for sort keys %expect;

# The ways to define a style
sub style {
    App::ansicolumn::Border->add_style(t_style => $_[0]);
    lines(App::ansicolumn::Border->new->{t_style});
}
my $frame = $expect{frame};
is style([ '┌─┬┐', '│.││', '└─┴┘' ]), $frame, 'a picture with the center';
is style([ '┌─┐', '│.│', '└─┘' ]), $expect{box}, 'a picture without the center';
is style([ '┌,─,┐', '│,.,│', '└,─,┘' ]), $expect{box}, 'a picture parted by commas';
is style([ '┌─┐', '│.│', '└─┘', 1 ]), '─|─|┌/│/└|┐ ┌/│ │/┘ └|┐/│/┘', 'a picture with a gap';
is style('box:1'), '─|─|┌/│/└|┐ ┌/│ │/┘ └|┐/│/┘', 'a gap';
is style('line:1'), $expect{line}, 'a gap for a style without the left and the right';
is style('fat-frame'), $expect{fat_frame}, 'a name with a hyphen';
is style('frame:lrc'), '||│/│/│|│/│/│|│/│/│', 'parts: the middle row goes through';
is style('frame:-tb'), '||│/│/│|│/│/│|│/│/│', 'parts not taken';
is lines(App::ansicolumn::Border->new->{frame}), $frame, 'the base style is not changed';

for ([ 'no_such:1' => qr/Unknown border style/ ], [ 'box foo' => qr/Unknown word "foo"/ ]) {
    my($def, $re) = @$_;
    ok !eval { style($def); 1 }, "$def: error";
    like $@, $re, "$def: message";
}

done_testing;

__DATA__
ascii_box:-|-|+/|/+|+/|/+|+/|/+
ascii_frame:-|-|+/|/+|+ +/| |/+ +|+/|/+
bottom_line:|─|//| / / |//
box:─|─|┌/│/└|┐┌/││/┘└|┐/│/┘
bracket:||┌/│/└|┐ ┌/│ │/┘ └|┐/│/┘
c_box:*|*|/*//*//*|*/ /*/*/ /*/*/ /*|*//*//*/
c_box2:*|*|/*/ */ *|* /*/*  */*/ *|* /* /*/
checker_box:▘|▗|▚/▚/▚|▚ ▚/▚ ▚/▚ ▚|▚/▚/▚
checker_frame:▘|▗|▚/▚/▚|▚/▚/▚|▚/▚/▚
comb:─||┌/│/│|┬/│/│|┐/│/│
corner: | |◲/ /◳|◱ ◲/   /◰ ◳|◱/ /◰
crop: | |⌏/ /⌍|⌎ ⌏/   /⌌ ⌍|⌎/ /⌌
dash_box:╴|╶|╷/╷/╶|╴╷/╵╷/╵╶|╴/╵/╵
dash_frame:╴|╶|╷/╷/╶|╴/╵/└|╴/╵/╵
double_ribbon:||//|╔╗/║║/╚╝|//
dumbbell:||//|▄/│/▀|//
fat_box:▀|▄|█/█/█|█ █/█ █/█ █|█/█/█
fat_dash_box:▘|▗|▘/▘/▚|▚ ▘/▗ ▘/▗ ▚|▚/▗/▗
fat_dash_frame:▘|▗|▘/▘/▚|▚/▗/▗|▚/▗/▗
fat_frame:▀|▄|█/█/█|█/█/█|█/█/█
fat_line:||//|█/░/█|//
fat_vbar:||//|▄/█/▀|//
frame:─|─|┌/│/└|┬/│/┴|┐/│/┘
heavy_bottom_line:|━|//| / / |//
heavy_box:━|━|┏/┃/┗|┓┏/┃┃/┛┗|┓/┃/┛
heavy_bracket:||┏/┃/┗|┓ ┏/┃ ┃/┛ ┗|┓/┃/┛
heavy_comb:━||┏/┃/┃|┳/┃/┃|┓/┃/┃
heavy_dash_box:╸|╺|╻/╻/╺|╸╻/╹╻/╹╺|╸/╹/╹
heavy_dash_frame:╸|╺|╻/╻/╺|╸/╹/┗|╸/╹/╹
heavy_dumbbell:||//|▄/┃/▀|//
heavy_frame:━|━|┏/┃/┗|┳/┃/┻|┓/┃/┛
heavy_hline:━|━|//| / / |//
heavy_ladder:━|━|//|┳/┃/┻|//
heavy_left_bracket:||┏/┃/┗|┏/┃/┗|//
heavy_line:||//|┃/┃/┃|//
heavy_mesh:|━|┃/┃/┣|┃/┃/╋|┃/┃/┫
heavy_page_frame:━|━|┏/┃/┗|//|┓/┃/┛
heavy_rake:|━|┃/┃/┗|┃/┃/┻|┃/┃/┛
heavy_ribbon:||//|┏┓/┃┃/┗┛|//
heavy_right_bracket:||//|┓/┃/┛|┓/┃/┛
heavy_shadow_box:━|▄|┏/┃/┗|┓ ┏/▐▌┃/▟▌┗|┓ /▐▌/▟▌
heavy_side_bracket:||┏/┃/┗|╻/┃/╹|┓/┃/┛
heavy_vbar:||//|╻/┃/╹|//
hline:─|─|//| / / |//
hsem:─||├/│/│|┼/│/│|┤/│/│
inner_box:▄|▀|▗/▐/▝|▖▗/▌▐/▘▝|▖/▌/▘
ladder:─|─|//|┬/│/┴|//
left:||//|//|//
left_bracket:||┌/│/└|┌/│/└|//
line:||//|│/│/│|//
mesh:|─|│/│/├|│/│/┼|│/│/┤
none:||//|//|//
outer_box:▀|▄|▛/▌/▙|▜▛/▐▌/▟▙|▜/▐/▟
page_frame:─|─|┌/│/└|//|┐/│/┘
paren:||⎛/⎜/⎝|⎞ ⎛/⎟ ⎜/⎠ ⎝|⎞/⎟/⎠
rake:|─|│/│/└|│/│/┴|│/│/┘
ribbon:||//|┌┐/││/└┘|//
right_bracket:||//|┐/│/┘|┐/│/┘
round_box:─|─|╭/│/╰|╮╭/││/╯╰|╮/│/╯
round_ribbon:||//|╭╮/││/╰╯|//
shadow:|▀| / / |▄ /█ /▀ |▄/█/▀
shadow_box:─|▄|┌/│/└|┐ ┌/▐▌│/▟▌└|┐ /▐▌/▟▌
side:||//|//|//
side_bracket:||┌/│/└|╷/│/╵|┐/│/┘
space:||//|//|//
stick:||//|╻/│/╹|//
thick_vbar:||//|▗/▐/▝|//
thin_shadow:|▀| / /▝|▖ /▌ /▘▝|▖/▌/▘
thin_shadow_box:─|▄|┌/│/└|┐ ┌/▐ │/▟ └|┐/▐/▟
vbar:||//|╷/│/╵|//
very_fat_box:█|█|██/██/██|██  ██/██  ██/██  ██|██/██/██
very_fat_frame:█|█|██/██/██|██/██/██|██/██/██
zebra_frame:▘|▗|▘/▘/▚|▚▘/▗▘/▗▚|▚/▗/▗
