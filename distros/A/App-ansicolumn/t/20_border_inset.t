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

# --inset=L,R: the margin between the lines of the border and the
# text, which is not a part of the border style.

App::ansicolumn::Border->add_style(
    t_lines => { top => '-', left => '|', center => '|', right => '|', bottom => '=' },
    t_open  => { left => '|', center => '|', right => '|' },
    t_empty => { left => [], center => '|' },
);

{
    my $b = App::ansicolumn::Border->new('t_lines')->inset(1, 1);
    is_deeply [ $b->inset ], [ 1, 1 ], 'inset tells the margin';
    is $b->get('left',   1), '| ',  'left: the line and the left margin';
    is $b->get('center', 1), ' | ', 'center: the right margin, the line and the left margin';
    is $b->get('right',  1), ' |',  'right: the right margin and the line';
    is $b->get('left',   0), '|-',  'the margin on the top row is the top line';
    is $b->get('center', 2), '=|=', 'the margin on the bottom row is the bottom line';

    $b->inset(2, 0);
    is $b->get('center', 1), '|  ', 'inset is changed, not added';
    is_deeply { $b->geometry },
	{ top => 1, bottom => 1, left => 1, center => 1, right => 1, inset => '2,0' },
	'geometry tells the lines and the inset apart';

    $b->style('t_lines:tb');
    is $b->get('left', 1), '  ', 'an edge closed up keeps the margin';
    is $b->get('left', 0), '--', 'and the top line goes through it';

    $b->style('t_open');
    is $b->get('left', 0), '|  ', 'without the top line the margin is spaces';
}

my $stdin = join '', map "$_\n", 1 .. 8;
sub col { ac->new(qw(-C2 -w40), @_)->exec($stdin) }
sub ask { ac->new(@_, '--ask-geometry')->exec('') }

like ask(qw(-DB -w80 -C2 --bs=box --inset=2)),   qr/ inset=2,2 /, '--inset=N is N,N';
like ask(qw(-DB -w80 -C2 --bs=box --inset=2,0)), qr/ inset=2,0 /, '--inset=L,R';
like ask(qw(-D  -w80 -C2 --inset=2)), qr/ inset=0,0 width=80 panes=2 span=40$/,
    'no border, no inset';
is col('--inset=3'), col(), '--inset without the border changes nothing';

{
    my @l = split /\n/, col(qw(-P5 --bs=box --inset=2), '--label=NW= %n ');
    is length($l[0]), 40, 'the top line with a label keeps the width';
    like $l[0], qr/^┌─* 1 ─+┐┌─* 2 ─+┐$/, 'the labels on the top line';
    is length($l[1]), 40, 'the width of a line';
    like $l[1], qr/^│  1 .*  ││  4 .*  │$/, 'the margin on both sides';
}

for my $bad (qw(-1 a 1,2,3 1, ,1)) {
    my $out = qx{"$^X" -Ilib script/ansicolumn --border --inset=$bad /dev/null 2>&1};
    isnt $? >> 8, 0, "--inset=$bad fails";
    like $out, qr/^\Q$bad\E: Invalid inset\.$/m, "--inset=$bad message";
}

# the built-in styles have the lines only, and the margin is 1 on both sides

is_deeply [ App::ansicolumn::Border->new->inset ], [ 1, 1 ], "inset is 1 on both sides by default";

{
    # a column of the margin: spaces on the middle row, and on the top
    # and the bottom row the line, or spaces without the line
    my $margin = sub {
	my($s, $place, $i) = @_;
	my @row = map { substr $s->get($place, $_), $i, 1 } 0 .. 2;
	my @line = map { length($_) ? $_ : ' ' } $s->get('top'), '', $s->get('bottom');
	3 == grep { $row[$_] eq $line[$_] } 0 .. 2;
    };
    my @bad;
    for my $name (grep !/^t_/, App::ansicolumn::Border->new->styles) {
	my $s = App::ansicolumn::Border->new($name)->inset(0, 0);
	for ([ left => -1 ], [ center => 0 ], [ center => -1 ], [ right => 0 ]) {
	    my($place, $i) = @$_;
	    my %w = map { length $s->get($place, $_) => 1 } 0 .. 2;
	    push @bad, "$name.$place: rows differ in width" if keys %w > 1;
	    push @bad, "$name.$place: has a margin"
		if length $s->get($place) and $margin->($s, $place, $i);
	}
    }
    is_deeply \@bad, [], 'no built-in style has a margin';
}

sub rows {
    my($style, $place) = @_;
    my $b = App::ansicolumn::Border->new($style);
    join '/', map { $b->get($place, $_) } 0 .. 2;
}
is rows('box',  'left'),   '┌─/│ /└─',       'box left';
is rows('box',  'center'), '─┐┌─/ ││ /─┘└─', 'box center: a margin on both sides';
is rows('vbar', 'left'),   ' / / ',          'vbar has the margin on the left';
is rows('vbar', 'center'), ' ╷ / │ / ╵ ',    'vbar center';
is rows('none', 'left'),   ' / / ',          'none has the margin, too';
is rows('fat_frame', 'right'), '▀█/ █/▄█',   'fat-frame: the margin is a part of the line';
is rows('right_bracket', 'right'), ' ┐/ │/ ┘', 'right-bracket';
is rows('shadow', 'left'), '  /  / ▀',       'the shadow does not start at the edge';
is rows('hline', 'center'), '─ ─/   /─ ─',   'hline is broken between the panes';
is rows('t_empty', 'left'), ' / / ',     'an empty list is no line';
is rows('bracket+line:c', 'left'), '┌ /│ /└ ', 'the ends stay in a style without the top line';
is rows('box+vbar', 'center'), rows('vbar', 'center'), 'all the parts of the last one';

# as many panes of -S as fit: the last one is not followed by the center
for (qw(none vbar box)) {
    my $less = $_ eq "vbar" ? 78 : 79;	# vbar has no line on the right
    like ask(qw(-B -w80 -S20), "--bs=$_"), qr/ panes=4 /, "-S20 -w80 --bs=$_: four panes";
    like ask("-w$less", qw(-B -S20), "--bs=$_"), qr/ panes=3 /, "-S20 -w$less --bs=$_: three panes";
    is length((split /\n/, ac->new(qw(-B -w80 -S20 --height=6), "--bs=$_", '--cm=BORDER=')
	->exec(join '', map "$_\n", 1 .. 24) =~ s/^(.*)$/sprintf '%-80s', $1/gemr)[0]), 80, "$_: within the width";
}

done_testing;
