use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use File::Spec;
use open IO => ':utf8', ':std';

use lib './t';
use ac;

# do not read the rc file of the user
$ENV{HOME} = File::Spec->rel2abs('t/home');

# STYLE:PARTS of --border-style: only the parts named are drawn,
# t b l r c (top, bottom, left, right, center) or n s w e for t b l r.

my $stdin = join '', map "$_\n", 1 .. 12;
sub run {
    ac->new(qw(-C2 -w40 --inset=1,0), "--label=S= %n/%N ", @_)->exec($stdin);
}
sub bs {
    my $style = shift;
    run('-P6', '--border', "--bs=$style", @_);
}
sub head {
    my($out, $n) = @_;
    join '', map "$_\n", (split /\n/, $out)[0 .. $n - 1];
}

# STYLE:DRAW:BLANK draws DRAW, leaves BLANK blank with its width, and
# closes up the others

my $rbc = bs('frame:rbc:l');
is head($rbc, 7), <<'END', 'frame:rbc:l';
  1                │ 6                │
  2                │ 7                │
  3                │ 8                │
  4                │ 9                │
  5                │ 10               │
──────── 1/3 ──────┴─────── 2/3 ──────┘
  11               │
END

is bs('frame:sec:w'),  $rbc, 'frame:sec:w is frame:rbc:l';
is bs('frame:rbcr:l'), $rbc, 'a part given twice';

is head(bs('frame:tbrc:l'), 6), <<'END', 'frame:tbrc:l';
───────────────────┬──────────────────┐
  1                │ 5                │
  2                │ 6                │
  3                │ 7                │
  4                │ 8                │
──────── 1/3 ──────┴─────── 2/3 ──────┘
END

my $rc = bs('frame:rc:l');
is head($rc, 1), "  1                │ 7                │\n", 'frame:rc:l';
unlike $rc, qr/[─┬┴┐┘]/, 'frame:rc:l has no horizontal line or corner';

is bs('box:tblrc'), bs('box'), 'box:tblrc is box';

# a list of two rows: the bottom row is the first one, as get_by_style
like +(split /\n/, bs('ascii-box:tblr:c'))[-1], qr/^\+-.*-\+$/,
    q(ascii-box:tblr:c bottom line);

{
    my $none = bs('box:-tblrc:lrc');
    unlike $none, qr/[─│┌┐└┘]/, 'box:-tblrc:lrc draws no line';
    # trailing spaces are stripped: see where the second pane starts
    my $second = sub { (split /\n/, shift)[0] =~ /^\D*\d+\D+(?=\d)/ ? $+[0] : -1 };
    is $second->($none), $second->((split /\n/, bs('box'), 2)[1]),
	'box:-tblrc:lrc keeps the width';
}

{
    my $heavy = bs('heavy-frame:rc:l');
    like   $heavy, qr/┃/,           'heavy-frame:rc:l has the lines';
    unlike $heavy, qr/[┏┓┗┛┳┻━]/,   'heavy-frame:rc:l has no corner or line';
}

is run('-P6', '--border=frame:rbc:l'), $rbc, '--border=frame:rbc:l';

{
    my $out = bs('frame:rbc:l', '--label=N= %F ');
    unlike head($out, 1), qr/─/, 'a top label without the top line';
}

is bs('line:c'), bs('line'), 'line has only the center';
unlike bs('line:t'), qr/│/, 'line:t has no center';

# the others are closed up
is head(run('-P5', '--border', '--bs=frame:c'), 1), " 1                 │ 6\n", 'frame:c';
is head(run('-P5', '--border', '--bs=frame:rbc'), 1),
    " 1                 │ 5                 │\n", 'frame:rbc';
is bs('frame:rb:'), bs('frame:rb'), 'frame:rb: is frame:rb';

# -DRAW names the parts not to draw
is bs('heavy-box:-c:c'), bs('heavy-box:tblr:c'), 'heavy-box:-c:c';
is bs('frame:-l'),       bs('frame:tbrc'),       'frame:-l';
is bs('frame:-l:l'),     bs('frame:tbrc:l'),     'frame:-l:l';
isnt bs('frame:-l'),     bs('frame:-l:l'),       'frame:-l is not frame:-l:l';

# the center drawn, the edges left blank
{
    my $out = bs('frame:c:lr');
    like $out, qr/^  1/, 'frame:c:lr leaves the left edge blank';
    is scalar(() = (split /\n/, $out)[0] =~ /│/g), 1, 'frame:c:lr draws the center';
}

# a blank top or bottom line: a line of spaces, where a label is shown
{
    my $out = bs('frame:rc:t');
    like +(split /\n/, $out)[0], qr/^ +│ +│$/, 'frame:rc:t has a blank top line, the lines through it';
    like +(split /\n/, $out)[1], qr/^ 1 /, 'frame:rc:t text on the second line';
    my $bottom = bs('frame:rc:b');
    my @line = split /\n/, $bottom;
    like $line[5], qr/1\/3/, 'frame:rc:b shows the label on the blank line';
    unlike $line[5], qr/─/, 'frame:rc:b draws no bottom line';
}

# an empty DRAW draws the parts not in BLANK
is bs('frame:'), bs('frame'), q(frame: is frame);
is bs('frame::'), bs('frame'), q(frame:: is frame);
is bs('fat-frame::c'), bs('fat-frame:tblr:c'), q(fat-frame::c leaves only the center blank);
isnt bs('frame:-tblrc'), bs('frame'), q(frame:-tblrc draws nothing);

{
    qx{"$^X" -Ilib script/ansicolumn --border --bs=random:r /dev/null 2>&1};
    is $? >> 8, 0, 'random:r';
}

{
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=heavy-box:x /dev/null 2>&1};
    isnt $? >> 8, 0, 'heavy-box:x fails';
    like $out, qr/heavy-box:x: Unknown border part\./, 'heavy-box:x message';
}

{
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=box:-x /dev/null 2>&1};
    like $out, qr/box:-x: Unknown border part\./, q(box:-x message);
}

done_testing;
