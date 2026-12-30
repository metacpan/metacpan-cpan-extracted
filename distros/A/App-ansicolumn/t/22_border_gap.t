use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use File::Spec;
use open IO => ':utf8', ':std';

use lib './t';
use ac;
use App::ansicolumn::Border;

# do not read the rc file of the user
$ENV{HOME} = File::Spec->rel2abs('t/home');

# A number after the parts of a style is the gap between the panes,
# which have lines of their own.

my $stdin = join '', map "$_\n", 1 .. 6;
sub bs {
    ac->new(qw(-C2 -w31 -P5 --border), "--bs=$_[0]", @_[1 .. $#_])->exec($stdin);
}

is bs('box:1'), <<'END', 'box:1';
┌─────────────┐ ┌─────────────┐
│ 1           │ │ 4           │
│ 2           │ │ 5           │
│ 3           │ │ 6           │
└─────────────┘ └─────────────┘
END
is bs('frame:bc1'), <<'END', 'frame:bc1: the parts and the gap';
 1            │ │ 5
 2            │ │ 6
 3            │ │
 4            │ │
──────────────┘ └──────────────
END

is bs('frame:0'), bs('box'), 'frame:0 is box';
is bs('box:0'), bs('box'), 'box:0 is box';
is bs('fat-box:0'), bs('fat-frame:0'), 'the gap of the style is replaced';
is bs('box:tblrc1'), bs('box:1'), 'with all the parts';
is bs('box:-1'), bs('box:1'), 'with none taken away';
is bs('box:-b2'), bs('box:tlrc2'), 'after the parts not to draw';
is bs('box::b1'), bs('box:tlrc1:b'), 'after the parts left blank';
is bs('box+box:c1'), bs('box:1'), 'in a combination';
is bs('box:1+heavy-box:c'), bs('box+heavy-box:c'), 'the center of another style has its own gap';
is bs('line:3'), bs('line'), 'no effect on a style without the edges';
like bs('box:10'), qr/^┌─+┐ {10}┌─+┐$/m, 'two figures';
like bs('box:1', '--label=NW=x', '--label=SE=%n'), qr/┌─x─+┐ ┌─x─+┐\n.*└─+1─┘ └─+2─┘/s, 'labels';

sub geometry {
    ac->new(qw(-DB -w50 -C3), "--bs=$_[0]", '--ask-geometry')->exec('');
}
is geometry('box:1'), "top=1 bottom=1 left=1 center=3 right=1 inset=1,1 width=50 panes=3 span=12\n",
    '--ask-geometry';

{
    App::ansicolumn::Border->new('box:1');
    is +App::ansicolumn::Border->new("box")->get("center", 1), ' ││ ', 'the style itself is not changed';
}

for ([ 'box:c1b'   => qr/box:c1b: Unknown border part\./ ],
     [ 'box:1:b1'  => qr/box:1:b1: More than one gap/ ],
     [ 'box:1:1'   => qr/box:1:1: More than one gap/ ]) {
    my($style, $re) = @$_;
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --bs=$style /dev/null 2>&1};
    isnt $? >> 8, 0, "$style fails";
    like $out, $re, "$style: message";
}

done_testing;
