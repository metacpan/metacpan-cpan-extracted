use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use Encode ();

use lib './t';
use ac;

# do not read the rc file of the user
use File::Spec;
$ENV{HOME} = File::Spec->rel2abs('t/home');

# ESC ] 2674 ; file=NAME ESC \ at the start of the text, or of a part of
# --pages: the name of the file, for %f and %F of a label, in place of
# that of the command line.  The value is percent-encoded UTF-8.

sub file { my($name, $text) = @_; "\e]2674;file=$name\e\\$text" }
sub out {
    my $in = shift;
    my $out = ac->new(qw(-w40 -C2 -P5 --border=box --inset=1), @_)->exec($in);
    utf8::is_utf8($out) ? $out : Encode::decode('UTF-8', $out);
}
sub names { my $out = shift; [ $out =~ /<(.*?)>/g ] }

my @F = ('--label', 'NW=<%F>');
my @f = ('--label', 'NW=<%f>');
my $two = file('dir/a.md', "a\n") . "\f" . file('dir/b.md', "b\n");

is_deeply(names(out(file('dir/a.md', "a\n"), @F)), ['dir/a.md'], '%F: the path');
is_deeply(names(out(file('dir/a.md', "a\n"), @f)), ['a.md'], '%f: the name');
is_deeply(names(out($two, '--pages', @f)), [qw(a.md b.md)], '--pages: each part');
is_deeply(names(out($two, '--pages', '-V', @f)), [qw(a.md b.md)], '--pages -V: side by side');
is_deeply(names(out(file('%E6%97%A5%3B%25.md', "a\n"), @f)), ['日;%.md'], 'percent-encoded');
is_deeply(names(out(file('a%1B%5B2J%0Ab', "a\n"), @f)), ['a[2Jb'], 'no control character in a name');
is_deeply(names(out("a\n", @f)), ['-'], 'none: the name of the command line');

unlike(out($two, @$_, @f), qr/\e|2674/, "taken out: @$_") for [], ['--pages'], ['--pages', '-V'];
unlike(out(file('a.md', "a b\n"), '-t'), qr/\e|2674/, 'taken out: -t');
like(out(file('a.md', "\e]2674;need=2\e\\head\ntext\n"), @f), qr/<a.md>.*head/s, 'with need after it');
unlike(out(file('a.md', "\e]2674;need=2\e\\head\ntext\n"), @f), qr/\e|2674/, '... both taken out');
like(out(file('a.md', "\n\ntext\n"), '--document', @f), qr/<a.md>/, 'before an empty line');
is(out("a\n", @f) =~ s/<->/<>/r =~ tr/\n//, out(file('x', "a\n"), @f) =~ tr/\n//, 'no line is added');

# %U and %D: a file above or below counts as a page there
subtest 'marks of the files above and below' => sub {
    my @mark = map { ('--mark', $_) } 'UP=^', 'UP_END=T', 'DOWN=v', 'DOWN_END=B';
    my $files = join "\f", map file("$_.md", $_ eq 'x' ? '' : "$_\n"), qw(a b x c x);
    my $l = sub { names(out(shift, '--pages', @mark, @_)) };
    is_deeply($l->($files, '--label', 'NW=<%U%f%D>'), [qw(Ta.mdv ^b.mdv ^c.mdB)], 'each file, but the empty ones');
    is_deeply($l->($files, '--page-label', 'NW=<%U%f%D>'), [qw(Ta.mdv ^b.mdv ^c.mdB)], 'a page label');
    is_deeply($l->(file('a.md', "a\n"), '--label', 'NW=<%U%f%D>'), ['Ta.mdB'], 'one file');
    is_deeply($l->(file('a.md', "a\n") . "\f" . file('b.md', "b\n"), '-V', '--label', 'NW=<%U%f%D>'),
              [qw(Ta.mdB Tb.mdB)], 'side by side: none');
};

# a name which does not fit in the pane is shortened, so that it does not
# go over the label at its right nor the next pane
subtest 'a long name' => sub {
    binmode Test::More->builder->$_, ':utf8' for qw(output failure_output);
    my $name = join '', 'a' .. 'z';
    my $long = file($name, "a\n") . "\f" . file('b.md', "b\n");
    my $top = sub { (split /\n/, out(shift, '--pages', '-V', '--no-page', @_))[0] };
    my @N = ('--label', 'NE= %n/%N @1');
    is($top->($long, '--label', 'NW= %f @1', @N),
       '┌ abcdefgh… ── 1/2 ┐┌ b.md ─────── 2/2 ┐', 'the end of a name is cut');
    is($top->($long, '--label', 'NW= %F @1', @N),
       '┌ …stuvwxyz ── 1/2 ┐┌ b.md ─────── 2/2 ┐', 'the start of a path is cut');
    is($top->($long, '--label', 'NW= %f @1'),
       '┌ abcdefghijklm… ──┐┌ b.md ────────────┐', 'without another label');
    my $wide = file('日本語' x 5, "a\n") . "\f" . file('b.md', "b\n");
    is($top->($wide, '--label', 'NW= %f @1', @N),
       '┌ 日本語日… ── 1/2 ┐┌ b.md ─────── 2/2 ┐', 'wide characters');
    is($top->($long, '--no-parallel', '--page-label', 'NW= %f @1', '--page-label', 'NE= %p @1') =~ tr/…//, 1, 'a page label');
    # in the first pane, and not over the other label of it
    like($top->(file($name, join '', map "$_\n", 1 .. 9),
		'--no-parallel', '-P5', '--page-label', 'NW= %f @1', @N),
	 qr/^┌ abcdefgh… ── 1\/3 ┐┌─+ 2\/3 ┐$/, 'a page label with the labels of the panes');
};

done_testing;
