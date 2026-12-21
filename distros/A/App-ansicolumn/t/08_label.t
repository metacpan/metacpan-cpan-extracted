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

# Nine lines in panes of three lines, two panes in a row: panes 1 and 2
# are on the first page, and pane 3 is on the second.
#
#   +-- 1 --++-- 2 --+
#   +-- 3 --+
#
my $stdin = join '', map "$_\n", 1 .. 9;
sub pages {
    ac->new(qw(-P5 -C2 -w30 --border --inset=1,0), @_)->exec($stdin);
}

# the border lines, top or bottom, of all the pages
sub borders {
    my($out, $corner) = @_;
    [ grep { /^\Q$corner\E/ } split /\n/, $out ];
}
sub top    { borders(shift, '┌') }
sub bottom { borders(shift, '└') }

subtest 'totals' => sub {
    is_deeply top(pages('--label', 'N= %n/%N ')),
	[ '┌──── 1/3 ────┐┌──── 2/3 ────┐',
	  '┌──── 3/3 ────┐' ],
	'%N is the number of all the panes';
    is_deeply bottom(pages('--page-label', 'SE= %p/%P ')),
	[ '└─────────────┘└──────── 1/2 ┘',
	  '└──────── 2/2 ┘' ],
	'%P is the number of all the pages';
};

subtest 'marks' => sub {
    is_deeply top(pages('--label', 'NW= %L ', '--label', 'NE= %R ')),
	[ '┌────────── > ┐┌─ < ─────────┐',
	  '┌─────────────┐' ],
	'%L and %R: a pane on the left and on the right in the row';
    is_deeply top(pages('--label', 'N= %U ')),
	[ '┌─────────────┐┌─────────────┐',
	  '┌───── ^ ─────┐' ],
	'%U: a page above';
    is_deeply bottom(pages('--label', 'S= %D ')),
	[ '└───── v ─────┘└───── v ─────┘',
	  '└─────────────┘' ],
	'%D: a page below';
};

subtest 'marks in a page label' => sub {
    my $out = pages('--page-label', 'SW= %U%D ');
    is_deeply bottom($out),
	[ '└ v ──────────┘└─────────────┘',
	  '└ ^ ──────────┘' ],
	'%U and %D by the page';
    $out = pages('--page-label', 'SW= %L%R ');
    is_deeply bottom($out),
	[ '└─────────────┘└─────────────┘',
	  '└─────────────┘' ],
	'%L and %R are empty in a page label';
};

subtest '--mark' => sub {
    is_deeply top(pages('--label', 'NW= %L ', '--label', 'NE= %R ',
			'--mark', 'LEFT=«', '--mark', 'RIGHT=»')),
	[ '┌────────── » ┐┌─ « ─────────┐',
	  '┌─────────────┐' ],
	'LEFT and RIGHT';
    is_deeply bottom(pages('--label', 'S= %D ', '--mark', 'down=more')),
	[ '└──── more ───┘└──── more ───┘',
	  '└─────────────┘' ],
	'the name is case-insensitive, and the mark can be a word';
    like pages('--mark', 'FOO=x'), qr/FOO: unknown mark/i, 'unknown name';
};

# The marks of the ends: where there is nothing in that direction
subtest 'end marks' => sub {
    my @mark = map { ('--mark', $_) }
	'LEFT=<', 'LEFT_END=[', 'RIGHT=>', 'RIGHT_END=]',
	'UP=^', 'UP_END=T', 'DOWN=v', 'DOWN_END=B';
    is_deeply top(pages('--label', 'N= %L%n%R ', @mark)),
	[ '┌──── [1> ────┐┌──── <2] ────┐',
	  '┌──── [3] ────┐' ],
	'%L and %R at the ends of the row';
    is_deeply bottom(pages('--label', 'S= %U%D ', @mark)),
	[ '└───── Tv ────┘└───── Tv ────┘',
	  '└───── ^B ────┘' ],
	'%U and %D at the first and the last page';
    is_deeply top(pages('--label', 'N= %L%n%R ', '--mark', 'right_end=]')),
	[ '┌───── 1> ────┐┌──── <2] ────┐',
	  '┌───── 3] ────┐' ],
	'an end mark by itself, and the name is case-insensitive';
};

# A label in the middle grows to the left first when its number gets
# a digit more, then to the right: it is placed from the narrowest
# one, that of the first pane and page
subtest 'a label in the middle grows to the left first' => sub {
    my $in = join '', map "$_\n", 1 .. 36;	# 12 panes
    my $out = ac->new(qw(-P5 -C2 -w30 --border --inset=1,0), '--label', 'N= %n/%N ')->exec($in);
    my @top = @{ top($out) };
    is scalar(@top), 6, 'six pages';
    is $top[3], '┌──── 7/12 ───┐┌──── 8/12 ───┐', 'one digit';
    is $top[4], '┌──── 9/12 ───┐┌─── 10/12 ───┐', 'one and two digits: /12 is at the same place';
    is $top[5], '┌─── 11/12 ───┐┌─── 12/12 ───┐', 'two digits';

    # the page number of a page label in the same way
    $out = ac->new(qw(-P5 -C1 -w15 --border --inset=1,0), '--page-label', 'S= %p/%P ')
	->exec(join '', map "$_\n", 1 .. 30);
    my @bottom = @{ bottom($out) };
    is $bottom[8],  '└─── 9/10 ────┘', 'page label: one digit';
    is $bottom[9],  '└── 10/10 ────┘', 'page label: two digits, longer on the left';

    # three digits: to the left, then to the right
    $out = ac->new(qw(-P5 -C1 -w16 --border --inset=1,0), '--label', 'S= %n/%N ')
	->exec(join '', map "$_\n", 1 .. 300);
    @bottom = @{ bottom($out) };
    is $bottom[8],  '└──── 9/100 ───┘', 'three digits: one';
    is $bottom[9],  '└─── 10/100 ───┘', 'three digits: two, to the left';
    is $bottom[99], '└─── 100/100 ──┘', 'three digits: three, to the right';

    # a label which does not change is in the middle as before
    is_deeply top(pages('--label', 'N= abc ')),
	[ '┌──── abc ────┐┌──── abc ────┐', '┌──── abc ────┐' ], 'no number';
};

subtest 'with other text' => sub {
    is_deeply top(pages('--label', 'NE= %n%R ')),
	[ '┌───────── 1> ┐┌────────── 2 ┐',
	  '┌────────── 3 ┐' ],
	'a mark beside the number';
};

# The files side by side: three files, two panes in a row
subtest 'parallel' => sub {
    my $out = ac->new(qw(-V -C2 -w30 --border --inset=1,0),
		      '--label', 'NW= %L ', '--label', 'NE= %R ', '--label', 'S= %n/%N ',
		      qw(t/08_label/a t/08_label/b t/08_label/c))->exec('');
    is_deeply top($out),
	[ '┌────────── > ┐┌─ < ─────────┐',
	  '┌─────────────┐' ],
	'%L and %R';
    is_deeply bottom($out),
	[ '└──── 1/3 ────┘└──── 2/3 ────┘',
	  '└──── 3/3 ────┘' ],
	'%N is the number of the files';
};

# One pane: no mark at all
subtest 'one pane' => sub {
    my $out = ac->new(qw(-P5 -C2 -w30 --border --inset=1,0),
		      '--label', 'NW= %L ', '--label', 'NE= %R ',
		      '--label', 'SW= %U ', '--label', 'SE= %D ')->exec("1\n2\n");
    is_deeply top($out),    [ '┌─────────────┐' ], 'top';
    is_deeply bottom($out), [ '└─────────────┘' ], 'bottom';
};

done_testing;
