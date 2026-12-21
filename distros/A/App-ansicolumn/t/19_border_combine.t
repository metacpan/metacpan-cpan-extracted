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

# STYLE+STYLE of --border-style: each part is taken from the last style
# which names it (all of them, when no part is named), and the parts
# named by none are closed up.

my $stdin = join '', map "$_\n", 1 .. 12;
sub bs {
    my $style = shift;
    ac->new(qw(-C2 -w40), "--label=S= %n/%N ", '-P6', '--border', "--bs=$style", @_)
	->exec($stdin);
}
sub lines { [ split /\n/, bs(@_) ] }

is bs('box+box:c'), bs('box'), 'box+box:c is box';
is bs('heavy-box:c+box'), bs('box'), 'the last one wins';
is bs('frame+frame::c'), bs('frame:tblr:c'), 'a part left blank by the last one';
is bs('box:-tblrc:c+line:c'), bs('line:c'), 'a part drawn by the last one';
is bs('box::c+line:c'), bs('box+line:c'), 'an empty DRAW is the parts not in BLANK';

{
    my $l = lines('box+heavy-box:c');
    like $l->[1], qr/^│ 1 +┃┃ 5 +│$/, 'the center of heavy-box in box';
}

{
    my $l = lines('box:tb+vbar:c');
    like $l->[0], qr/^─+│─+$/, 'a part of a style without the top line goes through it, without a gap';
    like $l->[1], qr/^ 1 +│ 5/, 'left and right closed up';
    unlike join("\n", @$l), qr/[╷╵]/, 'no end of the line of vbar';
}

{
    my $out = ac->new(qw(-DB -w80 -C2), '--bs=frame:rb+line:c', '--ask-geometry')->exec('');
    is $out, "top=0 bottom=1 left=0 center=1 right=1 inset=1,1 width=80 panes=2 span=37\n",
	'--ask-geometry';
}

{
    qx{"$^X" -Ilib script/ansicolumn --border --bs=box+random:c $0 2>&1};
    is $? >> 8, 0, 'random in a combination';
}

{
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=box+nosuch /dev/null 2>&1};
    isnt $? >> 8, 0, 'an unknown style fails';
    like $out, qr/Unknown style/, 'an unknown style: message';
    $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=box+line:x /dev/null 2>&1};
    like $out, qr/line:x: Unknown border part\./, 'an unknown part: message';
}

{
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=box+ /dev/null 2>&1};
    is $out, "box+: Unknown style.\n", 'a style without the name';
}

done_testing;
