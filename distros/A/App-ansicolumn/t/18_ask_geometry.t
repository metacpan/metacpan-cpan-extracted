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

# --ask-geometry prints the sizes of the border and the panes in one
# line of key=value, and reads no input.

sub ask {
    ac->new(@_, '--ask-geometry')->exec('');
}

is(ask(qw(-DBP20 -w80 -C2 --bs=heavy-box)),
   "top=1 bottom=1 left=1 center=2 right=1 inset=1,1 width=80 panes=2 span=36 height=20\n",
   "heavy-box, two panes");

is(ask(qw(-DB -w80 -C2 --bs=frame:rbc)),
   "top=0 bottom=1 left=0 center=1 right=1 inset=1,1 width=80 panes=2 span=37\n",
   "parts of the style, no height");

is(ask(qw(-D -w80 -C2)),
   "top=0 bottom=0 left=0 center=0 right=0 inset=0,0 width=80 panes=2 span=40\n",
   "no border");

is(ask(qw(-w80)),
   "top=0 bottom=0 left=0 center=0 right=0 inset=0,0 width=80\n",
   "panes decided by the input: not printed");

is(ask(qw(-B -w80 -S20 --bs=box)),
   "top=1 bottom=1 left=1 center=2 right=1 inset=1,1 width=80 panes=4 span=16\n",
   "pane width given");

is(ask(qw(-DB -w80 -C2 --bs=c-box)),
   "top=1 bottom=1 left=2 center=5 right=2 inset=1,1 width=80 panes=2 span=33\n",
   "wide border");

# the parts of the border style, from App::ansicolumn::Border
use App::ansicolumn::Border;
my $b = App::ansicolumn::Border->new;
$b->style('frame:rbc');
is_deeply({ $b->geometry },
	  { top => 0, bottom => 1, left => 0, center => 1, right => 1, inset => "1,1" },
	  "Border->geometry");

done_testing;
