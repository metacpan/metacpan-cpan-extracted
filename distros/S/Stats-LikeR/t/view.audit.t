#!/usr/bin/env perl
# view(): what a mutation analysis of its XS on 2026-12-29 found untested, and three
# bugs that fuzzing it found.
#
# view() has no R or Python counterpart that prints this table, so the tables here are
# the documented layout (README.md, "view"). The perl view() of 0.3421, which the XS
# replaced, printed the same ones for the same calls. A byte count is never pinned:
# t/view.size.t says why. The size checks below compare two counts, or a count with
# what B and Config say of the same perl.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use B ();
use Config;
use File::Temp ();
use Stats::LikeR 'view';

my $PTR = $Config{ptrsize};
sub size { return Stats::LikeR::_view_size($_[0]) }
# The table without its first and last lines, which are the same "# ..." line.
sub body {
	my $s = view(@_, return_only => 1, size => 0);
	my @l = split /\n/, $s;
	is($l[0], $l[-1], 'the first line is repeated as the last') if $l[0] ne $l[-1];
	return join("\n", @l[1 .. $#l - 1]) . "\n";
}
sub first_line {
	return (split /\n/, view(@_, return_only => 1, size => 0))[0];
}
sub dies_with { # the message has to start a line: usage errors follow a help screen
	my ($code, $msg, $name) = @_;
	my $ok = eval { $code->(); 1 };
	my $err = $ok ? 'it did not die' : $@;
	like($err, qr/^\Q$msg\E/m, $name);
}
{
	package Tied; # a scalar whose FETCH runs a sub
	sub TIESCALAR { my ($class, $code) = @_; return bless $code, $class }
	sub FETCH { return $_[0]->() }
	sub STORE { }
	package Text; # an object whose string conversion runs a sub
	use overload '""' => sub { $_[0][0]->() }, fallback => 1;
	package TiedArray;
	require Tie::Array;
	our @ISA = ('Tie::StdArray');
	package TiedHash;
	require Tie::Hash;
	our @ISA = ('Tie::StdHash');
}
sub churn { my @x = map { "zz$_" x 20 } 1 .. 500; my %h = map { $_ => [$_] } 1 .. 100; return }

# ---- three bugs, in 0.3422 to 0.3509 ----
# A first row whose FETCH emptied or moved the array was read after it was freed.
{
	my $f = [1, 2, 3];
	tie $f->[0], 'Tied', sub { @$f = (); churn(); return [7, 8] };
	my $s = eval { view($f, return_only => 1, size => 0) };
	ok(defined $s || length $@, 'a row whose FETCH empties the array does not crash');
	$f = [1, 2, 3];
	tie $f->[0], 'Tied', sub { push @$f, map { [5, 6] } 1 .. 5000 if @$f < 9; churn(); return [7, 8] };
	$s = view($f, n => 1, return_only => 1, size => 0);
	like($s, qr/^# AoA: /, 'a row whose FETCH grows the array is still an AoA row');
	like($s, qr/^0  7  8$/m, '... and is shown');
}
# An option's string conversion that drops the caller's other option.
{
	my $colors = { map { $_ => 31 } qw(caller_info hash array undef number string) };
	my $want = view([[1, 'x']], color => 1, colors => { %$colors }, return_only => 1, size => 0);
	my $na = bless [sub { undef $colors; churn(); return 'x' }], 'Text';
	is(view([[1, 'x']], color => 1, colors => $colors, na => $na, return_only => 1, size => 0),
		$want, '`colors` is held while `na` is converted');
	my $cols = [1, 0];
	$na = bless [sub { undef $cols; churn(); return 'x' }], 'Text';
	is(body([[1, 2]], cols => $cols, na => $na), "   1  0\n0  2  1\n", '`cols` is held while `na` is converted');
	my $f = [[1, 2]];
	$na = bless [sub { undef $f; churn(); return 'x' }], 'Text';
	is(body($f, na => $na), "   0  1\n0  1  2\n", 'the data is held while `na` is converted');
}
# A column name whose string conversion dies while the label column is taken out.
for my $at (1 .. 4) {
	my $n = 0;
	my $name = sub { return bless [sub { die "boom\n" if ++$n == $at; return 'a' }], 'Text' };
	my $ok = eval { view([{ a => 1, b => 2 }], cols => [$name->(), 'b', $name->()], row_names => 'b', return_only => 1); 1 };
	ok(!$ok && $@ eq "boom\n", "a column name that dies at its conversion $at dies as itself");
}

# ---- cutting and measuring a cell ----
is(body([['abc']], max_width => 1, ellipsis => ''), "   0\n0  a\n", 'max_width 1 with no ellipsis keeps one column');
is(body([["ab\x{4e2d}cd"]], max_width => 5, ellipsis => '..'), "   0   \n0  ab..\n",
	'nothing is kept after a wide character that did not fit');
is(body([['abc']], max_width => 2, ellipsis => "\0."), "   0 \n0  a\0.\n", 'a NUL in the ellipsis takes no column');
is(body([["\0a"]], max_width => 1, ellipsis => ''), "   0\n0  \0a\n", 'a NUL adds nothing to the width');
is(body([["\t"], ["\r"], ["\n"], ['abc']]), "   0  \n0  \\t \n1  \\r \n2  \\n \n3  abc\n", 'an escaped tab, return or newline is two columns');
is(body([["\tab"]], max_width => 1, ellipsis => ''), "   0\n0  \\\n", 'and can be cut between its two');
is(body([["\xc3\xa9", "\xe9" x 6]], max_width => 4, ellipsis => "\x{2026}"),
	"   0  1   \n0  \xc3\xa9  \xc3\xa9\xc3\xa9\xc3\xa9\xe2\x80\xa6\n",
	'encoding a cut Latin-1 cell leaves the cell before it alone');

# ---- which rows and columns there are ----
is(first_line({ a => [], b => [] }), "# HoA: 0 rows x 2 cols\t(showing 0 rows)", 'a HoA of empty columns has no rows');
is(first_line([[], []]), "# AoA: 2 rows x 0 cols\t(showing 2 rows)", 'an AoA of empty rows has no columns');
is(first_line([[1, 2], [3, 4, 5]], n => 0), "# AoA: 2 rows x 2 cols\t(showing 0 rows)", 'n => 0 reads the columns off the first row alone');
is(body({ r => { a => 1, b => 2 } }, row_names => 'a'), "a  b\nr  2\n", 'a HoH column named by row_names is left out');
is(body({ map { $_ => { x => 1 } } "ab\x{3b1}", "ab\xe9", 'abz', "ab\xe9z" }, n => 2),
	"row_name  x\nabz       1\nab\xe9       1\n# ... 2 more rows\n", 'Latin-1 and UTF-8 row keys sort by character');
{
	my $f = [[1, 2, 3], [4]];
	$f->[3] = [5];
	view($f, return_only => 1);
	ok(!exists $f->[2], 'a missing row is not created');
	my $row = [1];
	$row->[2] = 3;
	view([$row], return_only => 1);
	ok(!exists $row->[1], 'nor is a missing cell');
}

is(body({ "aa\x{3b1}" => { x => 1 }, "ab\xe9" => { x => 2 } }, n => 1),
	"row_name  x\naa\xce\xb1       1\n# ... 1 more row\n", '... from the second character on, too');

# ---- colors ----
{
	my $s = view([[1, 'x', undef]], color => 1, return_only => 1, size => 0);
	is((split /\n/, $s)[2], "\e[97m0\e[0m  \e[94m1\e[0m  \e[93mx\e[0m  \e[91mundef\e[0m",
		'the default colors of a numeric label, a number, a string and undef');
	is(view({}, color => 1, return_only => 1, size => 0),
		"\e[96m# Hash: 0 rows x 0 cols\t(showing 0 rows)\e[0m\n\e[35m\e[0m\n\e[96m# Hash: 0 rows x 0 cols\t(showing 0 rows)\e[0m\n",
		'an empty hash has an empty header');
	my $fh = File::Temp->new;
	unlike(view([[1]], to => $fh), qr/\e/, 'a file is not a terminal, so it gets no color');
}

# ---- printing ----
{
	my $out = '';
	open my $fh, '>', \$out or die $!;
	my $s = do { local $\ = '0'; view([[1]], to => $fh) };
	close $fh;
	is($out, $s . '0', 'a $\ of "0" is written');
}

# ---- messages, from their first character ----
my $E = 'view: error: ';
dies_with(sub { view(undef) }, $E . 'undefined data in first position', 'undef data');
dies_with(sub { view([[1]], 'n') }, $E . 'arguments after the data must be name => value pairs', 'an odd list');
dies_with(sub { view([[1]], undef, 1) }, $E . 'an option name is undefined', 'an undef name');
dies_with(sub { view([[1]], n => 1, rows => 1) }, $E . "pass either 'n' or 'rows', not both", 'n and rows');
dies_with(sub { view([[1]], n => 'x') }, $E . "'n'/'rows' must be a non-negative integer", 'a bad n');
dies_with(sub { view([[1]], max_width => 'x') }, $E . "'max_width' must be a non-negative integer", 'a bad max_width');
dies_with(sub { view([[1]], cols => 'a') }, $E . "'cols' must be an ARRAY reference", 'cols that is no array');
dies_with(sub { view([{ a => 1 }], cols => [undef, 'a']) }, $E . "a name in 'cols' is undefined", 'an undef first name in cols');
dies_with(sub { view(\1) }, $E . 'expected an ARRAY (AoH) or HASH (HoA/HoH) reference, got SCALAR', 'a scalar reference');
dies_with(sub { view(bless {}, 'ARRAY') }, 'Not an ARRAY reference', 'a hash blessed into ARRAY');
dies_with(sub { view(bless [], 'HASH') }, 'Not a HASH reference', 'an array blessed into HASH');
dies_with(sub { view({ a => [1], b => bless({}, 'ARRAY') }) }, 'Not an ARRAY reference', 'a column that is a hash blessed into ARRAY');
dies_with(sub { view([[1]], gap => '1' . '0' x 18, return_only => 1) }, 'view: the table is too large to render', 'a gap of 1e18')
	if $PTR == 8; # 1e18 bytes is more than any 64-bit system addresses

# ---- _view_size() ----
# An SV head with no body, which is what an integer takes.
my $head = size(\(my $int = 1));
is($head % 4, 0, 'an integer is a whole head');
{
	my @a = (1) x 10;
	@a = (); # keeps its block
	my $slots = B::svref_2object(\@a)->MAX + 1;
	cmp_ok($slots, '>=', 10, 'an emptied array keeps its slots');
	is(size(\@a) - size([]), $slots * $PTR, 'each of them is a pointer');
	@a = (1) x 10;
	my $all = size(\@a) - 10 * $head;
	shift @a for 1 .. 4;
	is(size(\@a), $all + 6 * $head, 'shift() leaves the slots it passes');
	my %h = (a => 1);
	delete $h{a};
	is(size(\%h) - size({}), (B::svref_2object(\%h)->MAX + 1) * $PTR, 'an emptied hash keeps its buckets');
	my $before = size(\%h);
	my @k = keys %h;
	cmp_ok(size(\%h), '>', $before, 'an iterator is counted');
	# the key is in both hashes, so the second one adds its entry (3 pointers) and its value
	my %e = (k => 1);
	delete $e{k};
	is(size([{ k => 1 }, { k => 1 }]) - size([{ k => 1 }, \%e]), 3 * $PTR + $head, 'a shared key is counted once');
}
{
	my $s = 'x' x 100;
	is(size(\$s) - $head, 2 * $PTR + B::svref_2object(\$s)->LEN, 'a string is a head, two lengths and its buffer');
	my ($x, $y) = map { $_ x 50 } 'x', 'y';
	my $cells = sub { return size(\@_) - (B::svref_2object(\@_)->MAX + 1) * $PTR }; # @_ has the scalars themselves
	is($cells->($x, $y) - $cells->($x, $x), size(\$y), 'a cell that is there twice is counted once');
	my $long = 'z' x 5000;
	my $copies = [$long, $long, $long];
	my $flag = B->can('SVf_IsCOW') ? B::SVf_IsCOW() : 0;
	my $cow = grep { my $o = B::svref_2object(\$_); $o->LEN && $o->FLAGS & $flag } @$copies;
	my $n = $cow == 3 ? 1 : 3 - $cow; # 1 where perl copies on write, from 5.20; 3 before
	my $got = size($copies);
	ok($got >= 5000 * $n && $got < 5000 * ($n + 1), "$n buffer(s) under three copies of a string are counted $n time(s)");
	my $obj = bless \(my $t = 'x' x 1000), 'Obj';
	cmp_ok(size($obj), '>', 1000, "a blessed scalar's string is counted");
}
{
	tie my @a, 'TiedArray';
	tie my %h, 'TiedHash';
	my $magic = size(\@a) - size([]);
	cmp_ok($magic, '>', 0, "a tied array's magic is counted");
	is(size(\%h) - size({}), $magic, "and a tied hash's, which is as large");
	my $plain = bless \(my $p = 1), 'Obj'; # blessing gives a scalar the body that magic needs
	tie my $t, 'Tied', sub { 1 };
	is(size(\$t) - size($plain), $magic, "and a tied scalar's");
}
{ # 40 hashes, so that some key is in the bucket a bad walk leaves out; a value outweighs the rest of its hash
	my $short = 0;
	for my $i (1 .. 40) {
		my %h = map { ("k$i.$_" => chr(65 + $_) x 5000) } 1 .. 20;
		$short++ if size(\%h) < 20 * 5000;
	}
	is($short, 0, 'every bucket of a hash is read');
}
dies_with(sub { Stats::LikeR::_view_size(1) }, '_view_size: not a reference', '_view_size() of a number');
dies_with(sub { Stats::LikeR::_view_size_fmt(2**64) }, '_view_size_fmt: bytes must be a whole number from 0 to 2**64 - 1', '_view_size_fmt() of 2**64');

# ---- _render_grid(), which prints summary()'s table ----
{
	my @grid = ('K', 1, ['c'], ['r'], [[1]]);
	my $quiet = sub { return Stats::LikeR::_render_grid(@grid, @_, return_only => 1) };
	is((split /\n/, $quiet->(0))[1], '0  c', 'a label header of 0 is a header');
	is((split /\n/, $quiet->(undef))[1], '   c', 'and undef is none');
	my $usage = 'Usage: Stats::LikeR::_render_grid(';
	dies_with(sub { Stats::LikeR::_render_grid(@grid) }, $usage, 'five arguments');
	dies_with(sub { Stats::LikeR::_render_grid(@grid, 'h', 'na') }, $usage, 'an odd option list');
	for my $k (2 .. 4) {
		my @g = (@grid, 'h');
		$g[$k] = {};
		dies_with(sub { Stats::LikeR::_render_grid(@g, return_only => 1) }, '_render_grid: cols, labels and raw must be array references', "argument $k is no array");
	}
	dies_with(sub { $quiet->('h', nope => 1) }, "_render_grid: unknown option 'nope'", 'an unknown option');
}

SKIP: {
	eval { require Test::LeakTrace; 1 } or skip 'Test::LeakTrace is not installed', 4;
	my $f = [{ a => 1, b => 2 }, { a => undef, b => 'x' }];
	view($f, return_only => 1); # once first, so that what is made once is not a leak
	Test::LeakTrace::no_leaks_ok(sub { view($f, return_only => 1, cols => ['b', 'a'], row_names => 'a') }, 'no leak: a label column taken out');
	my $boom = bless [sub { die "boom\n" }], 'Text';
	Test::LeakTrace::no_leaks_ok(sub { eval { view($f, return_only => 1, cols => [$boom, 'b'], row_names => 'b') } }, 'no leak: a column name that dies');
	Test::LeakTrace::no_leaks_ok(sub { eval { view($f, return_only => 1, na => $boom) } }, 'no leak: an option that dies');
	my $bad = [{ a => $boom, b => 2 }];
	Test::LeakTrace::no_leaks_ok(sub { eval { view($bad, return_only => 1) } }, 'no leak: a cell that dies');
}
done_testing;
