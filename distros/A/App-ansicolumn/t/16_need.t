use v5.14;
use warnings;
use utf8;
use Test::More 0.98;

use lib './t';
use ac;
use Encode qw(decode_utf8);
use File::Temp qw(tempdir);

# do not read the rc file of the user
use File::Spec;
$ENV{HOME} = File::Spec->rel2abs('t/home');

# ESC ] 2674 ; need=N ESC \ at the start of a line: the line needs N
# lines in the pane, itself included, and goes to the next pane when
# they are not left, as .ne of roff does.  mdee gives it to headings.

my $GS = "\x1D";

sub out {
    my($in, @opt) = @_;
    my $d = ac->new(@opt)->exec($in);
    utf8::is_utf8($d) ? $d : decode_utf8($d);
}

sub panes {
    my($out, $n) = (@_, 3);
    my @pane;
    for my $line (split /\n/, $out, -1) {
	for my $i (0 .. $n - 1) {
	    my $text = length $line > $i * 10 ? substr($line, $i * 10, 10) : '';
	    push @{$pane[$i]}, $text =~ s/ +$//r;
	}
    }
    pop @$_ for @pane;		# after the last newline
    \@pane;
}

sub need { my $n = shift; "\e]2674;need=$n\e\\@_" }
sub text { join "\n", @_, '' }

my @P = qw(-C3 -S10 --no-border --inset=0 --height=6);
my @T = qw(t1 t2 t3 t4);

{
    my $o = out(text(qw(a b c), '', need(4, 'h'), '', @T), @P);
    my $p = panes($o);
    is_deeply($p->[0], [ qw(a b c), '', '', '' ], 'not enough: the pane is left');
    is_deeply($p->[1], [ 'h', '', @T ], 'not enough: in the next pane');
    unlike($o, qr/\e|2674/, 'no sequence in the output');
}

{
    my $p = panes(out(text('a', '', need(4, 'h'), '', @T), @P));
    is_deeply($p->[0], [ 'a', '', 'h', '', qw(t1 t2) ], 'just enough: not moved');
}

{
    my $p = panes(out(text(qw(a b c), '', 'h', '', @T), @P));
    is_deeply($p->[0], [ qw(a b c), '', 'h', '' ], 'without need: not moved');
}

{
    my $p = panes(out(text(qw(a b c d), need(4, 'h'), 't'), @P));
    is_deeply($p->[0], [ qw(a b c d h t) ], 'all the rest fits: not moved');
}

{
    my $p = panes(out(text('a', need(7, 'h'), 1 .. 8), @P));
    is_deeply($p->[0], [ 'a', 'h', 1 .. 4 ], 'more than a pane: ignored');
    $p = panes(out(text('a', need(6, 'h'), 1 .. 8), @P));
    is_deeply($p->[1], [ 'h', 1 .. 5 ], 'as many as a pane');
}

{
    my $in = text('a', '', need(4, 'h' x 12), '', @T);
    my $p = panes(out($in, @P, '--linestyle=wrap'));
    is_deeply($p->[0], [ 'a', ('') x 5 ], 'folded line: the added line is needed, too');
    is_deeply($p->[1], [ 'h' x 10, 'hh', '', qw(t1 t2 t3) ], 'folded line: kept together');
}

# a heading and an image, with and without an empty line between them
{
    my $g = join $GS, qw(g1 g2 g3);
    my $p = panes(out(text(qw(a b), need(4, 'h'), $g, 't'), @P, '--intact'));
    is_deeply($p->[0], [ qw(a b h g1 g2 g3) ], 'group: fits');
    $p = panes(out(text(qw(a b c), need(4, 'h'), $g, 't'), @P, '--intact'));
    is_deeply([ @{$p->[1]}[0 .. 4] ], [ qw(h g1 g2 g3 t) ], 'group: goes with the line');
    $p = panes(out(text(qw(a b), need(5, 'h'), '', $g, 't'), @P, '--intact'));
    is_deeply([ @{$p->[1]}[0 .. 5] ], [ 'h', '', qw(g1 g2 g3 t) ], 'group after an empty line: goes with the line');
}

{
    my $p = panes(out(text(qw(a b c), '', need(4, 'h'), '', @T), @P, '-D'));
    is_deeply($p->[1], [ 'h', '', @T ], 'document mode');
    $p = panes(out(text('a', '', need(6, 'h1'), '', need(4, 'h2'), '', @T), @P, '-D'));
    is_deeply($p->[1], [ 'h1', '', 'h2', '', qw(t1 t2) ], 'two headings');
}

# The first line of a paragraph is not isolated at the bottom of a pane
# in the document mode.  The line which needs it goes with it.
{
    my $o = sub { panes(out(text(@_), @P, '-D')) };
    my $p = $o->(qw(a b), '', need(3, 'h'), '', 'p1', '', 't');
    is_deeply($p->[0], [ qw(a b), '', 'h', '', 'p1' ], 'a paragraph of one line: not moved');
    is($p->[1][0], 't', 'a paragraph of one line: the next pane');
    $p = $o->(qw(a b), '', need(3, 'h'), '', 'p1', 'p2');
    is_deeply($p->[0], [ qw(a b), ('') x 4 ], 'a paragraph of two lines: the pane is left');
    is_deeply([ @{$p->[1]}[0 .. 3] ], [ 'h', '', 'p1', 'p2' ], 'a paragraph of two lines: goes with the line');
    $p = $o->(qw(a b), '', need(3, 'h'), '', 'p' x 12);
    is_deeply([ @{$p->[1]}[0 .. 3] ], [ 'h', '', 'p' x 8, 'pppp' ], 'a folded line: goes with the line');
    $p = $o->('a', need(5, 'h1'), '', need(3, 'h2'), '', 'p1', 'p2');
    is_deeply($p->[1], [ 'h1', '', 'h2', '', 'p1', 'p2' ], 'two headings: go with the paragraph');
    $p = $o->('a', '', need(3, 'h'), '', 'p1', 'p2', 'p3');
    is_deeply($p->[0], [ 'a', '', 'h', '', 'p1', 'p2' ], 'two lines of the paragraph fit: not moved');
    $p = panes(out(text(qw(a b), '', need(3, 'h'), '', 'p1', 'p2'), @P));
    is_deeply($p->[0], [ qw(a b), '', 'h', '', 'p1' ], 'with --isolation: not moved');
}

# the sequence is of the first line only, and is taken out in any case
{
    my $seq = "\e]2674;foo=1;need=4;bar\a";
    my $p = panes(out(text(qw(a b c), '', "${seq}h", '', @T), @P));
    is_deeply($p->[1], [ 'h', '', @T ], 'unknown keys are ignored, and BEL is taken');
    unlike(out(text("\e]2674;foo\e\\h"), @P), qr/\e|2674/, 'unknown keys only');
    unlike(out(text(need('x', 'h')), @P), qr/\e|2674/, 'not a number');
    like(out(text("\e]8;;http://a/\e\\h\e]8;;\e\\"), @P), qr{\e\]8;;http://a/}, 'other OSC is left');
}

{
    my $dir = tempdir(CLEANUP => 1);
    my @f = map { "$dir/$_" } qw(x y);
    for (@f) { open my $fh, '>', $_ or die; print $fh text('a', need(4, 'h')) }
    unlike(out(undef, qw(-V -S10 --no-border --inset=0), @f), qr/2674/, 'side by side: taken out');
    unlike(out(text(need(4, 'a b')), '-t'), qr/2674/, 'table: taken out');
    unlike(out(text(need(4, 'a'), 'b')), qr/2674/, 'no height: taken out');
}

done_testing;
