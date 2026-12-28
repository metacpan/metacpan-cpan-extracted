#!/usr/bin/env perl
#
# cfilter() against R's Filter() and dplyr's select(), and pandas'
# DataFrame.filter().
#
# PROVENANCE
#
# %AQ to %SELECT are the frozen output of t/cfilter.R.pandas.R under R 4.6.2 and
# dplyr 1.2.1: Filter() and Filter(Negate(f), ...) as documented in
# src/library/base/man/funprog.Rd, on datasets::airquality[1:12, ] and on a frame
# whose columns make each function exactly 0; and select() with all_of(),
# matches() and where() (dplyr's man/select.Rd).
# @PANDAS is the output of t/cfilter.R.pandas.py under pandas 3.0.4: the cases of
# pandas/tests/frame/methods/test_filter.py, each named after its test.
# Re-run:  Rscript t/cfilter.R.pandas.R ; python3 t/cfilter.R.pandas.py
# This test never runs R or Python.
#
# TOLERANCE: only the correlations are inexact.  1e-12 absolute; the worst
# disagreement seen on a double build is 1.1e-16.
#
# DELIBERATE DIFFERENCES
#   - DataFrame.filter(items = [...]) drops a name that is not a column
#     (test_filter items, test_filter_different_dtype); cfilter() dies, as
#     all_of() does.
#   - The result is a hash, so the order of items (test_filter_keep_order) is
#     not kept.
#   - Filter() takes an NA from the predicate as false; an undef is false here.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::Exception; # throws_ok
use Test::More;
use Stats::LikeR qw(cfilter sd var mean median sum min max cor);

# R version 4.6.2 (2026-10-29) dplyr 1.2.1 
my %AQ = (
	'Ozone' => [41, 36, 12, 18, undef, 28, 23, 19, 8, undef, 7, 16],
	'Solar.R' => [190, 118, 149, 313, undef, undef, 299, 99, 19, 194, undef, 256],
	'Wind' => [7.4000000000000004, 8.0000000000000000, 12.5999999999999996, 11.5000000000000000, 14.3000000000000007, 14.9000000000000004, 8.5999999999999996, 13.8000000000000007, 20.1000000000000014, 8.5999999999999996, 6.9000000000000004, 9.6999999999999993],
	'Temp' => [67, 72, 74, 62, 56, 66, 65, 59, 61, 69, 74, 69],
	'Month' => [5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5],
	'Day' => [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12],
);
my %Z = (
	'const' => [3, 3, 3, 3],
	'zero' => [0, 0, 0, 0],
	'bal' => [-2, -1, 1, 2],
	'low0' => [0, 1, 5, 2],
	'high0' => [-4, 0, -1, -7],
	'mid0' => [-9, 0, 0, 1],
	'up' => [1, 2, 4, 9],
);
my %FILTER = (
	'Z sd keep' => ['bal', 'high0', 'low0', 'mid0', 'up'],
	'Z sd remove' => ['const', 'zero'],
	'Z var keep' => ['bal', 'high0', 'low0', 'mid0', 'up'],
	'Z var remove' => ['const', 'zero'],
	'Z mean keep' => ['const', 'high0', 'low0', 'mid0', 'up'],
	'Z mean remove' => ['bal', 'zero'],
	'Z median keep' => ['const', 'high0', 'low0', 'up'],
	'Z median remove' => ['bal', 'mid0', 'zero'],
	'Z sum keep' => ['const', 'high0', 'low0', 'mid0', 'up'],
	'Z sum remove' => ['bal', 'zero'],
	'Z min keep' => ['bal', 'const', 'high0', 'mid0', 'up'],
	'Z min remove' => ['low0', 'zero'],
	'Z max keep' => ['bal', 'const', 'low0', 'mid0', 'up'],
	'Z max remove' => ['high0', 'zero'],
	'AQ sd > 5 omit' => ['Ozone', 'Solar.R', 'Temp'],
	'AQ sd omit remove' => ['Month'],
	'AQ mean > 20 omit' => ['Ozone', 'Solar.R', 'Temp'],
	'AQ length == 12 omit' => ['Day', 'Month', 'Temp', 'Wind'],
	'AQ anyNA keep' => ['Ozone', 'Solar.R'],
	'AQ anyNA remove' => ['Day', 'Month', 'Temp', 'Wind'],
);
# cor(col, AQ$Ozone or AQ$Temp, use = "complete.obs"), Month (constant) left out
my %COR = (
	'Ozone' => { 'Ozone' => 1, 'Solar.R' => 0.15231747298672413, 'Wind' => -0.40166691481200706, 'Temp' => 0.0032950510789475076, 'Day' => -0.6931999718019547 },
	'Ozone n' => { 'Ozone' => 10, 'Solar.R' => 8, 'Wind' => 10, 'Temp' => 10, 'Day' => 10 },
	'Temp' => { 'Ozone' => 0.0032950510789475076, 'Solar.R' => 0.094388762012880836, 'Wind' => -0.59977355489347894, 'Temp' => 1, 'Day' => 0.017304130976535905 },
	'Temp n' => { 'Ozone' => 10, 'Solar.R' => 9, 'Wind' => 12, 'Temp' => 12, 'Day' => 12 },
);
my %ABOVE = (
	'Ozone 0.3' => ['Day', 'Ozone', 'Wind'],
	'Ozone 0.6' => ['Day', 'Ozone'],
	'Temp 0.3' => ['Temp', 'Wind'],
	'Temp 0.6' => ['Temp'],
	'cor with a' => ['a', 'c'],
	'cor with d' => ['d'],
);
my %O = (
	'a' => [-1, 1, -1, 1],
	'b' => [-1, -1, 1, 1],
	'c' => [-2, 2, -2, 2],
	'd' => [1, -1, -1, 1],
);
my %SELECT = (
	'all_of' => ['Day', 'Temp'],
	'-all_of' => ['Month', 'Ozone', 'Solar.R', 'Wind'],
	'all_of none' => [],
	'matches ^S' => ['Solar.R'],
	'-matches ^S' => ['Day', 'Month', 'Ozone', 'Temp', 'Wind'],
	'matches n' => ['Month', 'Ozone', 'Wind'],
	'-matches n' => ['Day', 'Solar.R', 'Temp'],
	'matches \.' => ['Solar.R'],
	'-matches \.' => ['Day', 'Month', 'Ozone', 'Temp', 'Wind'],
	'matches a' => ['Day', 'Solar.R'],
	'-matches a' => ['Month', 'Ozone', 'Temp', 'Wind'],
	'matches ^[MD]' => ['Day', 'Month'],
	'-matches ^[MD]' => ['Ozone', 'Solar.R', 'Temp', 'Wind'],
	'matches o|y$' => ['Day', 'Month', 'Ozone', 'Solar.R'],
	'-matches o|y$' => ['Temp', 'Wind'],
	'matches x' => [],
	'-matches x' => ['Day', 'Month', 'Ozone', 'Solar.R', 'Temp', 'Wind'],
	'where is mean > 10' => ['Ozone', 'Solar.R', 'Temp', 'Wind'],
);
# pandas 3.0.4
my @PANDAS = (
	[ 'test_filter items', { "A" => [1, 2], "B" => [3, 4], "C" => [5, 6], "D" => [7, 8] }, ["A", "B"], { "A" => [1, 2], "B" => [3, 4] } ],
	[ 'test_filter like', { "A" => [1, 2], "B" => [3, 4], "C" => [5, 6], "D" => [7, 8], "AA" => [1, 1] }, qr/A/, { "A" => [1, 2], "AA" => [1, 1] } ],
	[ 'test_filter like with ints in column names', { "0" => [0, 0, 0], "1" => [0, 0, 0], "_A" => [0, 0, 0], "_B" => [0, 0, 0] }, qr/_/, { "_A" => [0, 0, 0], "_B" => [0, 0, 0] } ],
	[ 'test_filter regex with ints in column names', { "A1" => [0, 0, 0], "1" => [0, 0, 0], "B" => [0, 0, 0], "2" => [0, 0, 0], "C" => [0, 0, 0] }, qr/^[0-9]+$/, { "1" => [0, 0, 0], "2" => [0, 0, 0] } ],
	[ 'test_filter unicode columns', { "A" => [1, 2], "\x{2202}" => [3, 4], "C" => [5, 6], "D" => [7, 8] }, qr/C/, { "C" => [5, 6] } ],
	[ 'test_filter_regex_search [A]+', { "A" => [1, 2], "B" => [3, 4], "C" => [5, 6], "D" => [7, 8], "AA" => [1, 1] }, qr/[A]+/, { "A" => [1, 2], "AA" => [1, 1] } ],
	[ 'test_filter_regex_search BB', { "aBBa" => [1, 2], "BBaBB" => [1, 2], "aCCa" => [1, 2], "aCCaBB" => [1, 2] }, qr/BB/, { "aBBa" => [1, 2], "BBaBB" => [1, 2], "aCCaBB" => [1, 2] } ],
	[ 'test_filter_unicode a', { "a" => [1, 2], "\x{3042}" => [3, 4] }, qr/a/, { "a" => [1, 2] } ],
	[ 'test_filter_unicode \\x{3042}', { "a" => [1, 2], "\x{3042}" => [3, 4] }, qr/\x{3042}/, { "\x{3042}" => [3, 4] } ],
	[ 'test_filter_unicode items', { "a" => [1, 2], "\x{3042}" => [3, 4] }, ["\x{3042}"], { "\x{3042}" => [3, 4] } ],
	[ 'test_filter_corner items', {  }, [], {  } ],
	[ 'test_filter_corner like', {  }, qr/foo/, {  } ],
	[ 'test_filter_regex_non_string', { "STRING" => [1, 3, 5], "123" => [2, 4, 6] }, qr/STRING/, { "STRING" => [1, 3, 5] } ],
	[ 'test_filter_keep_order', { "A" => [1, 2, 3], "B" => [4, 5, 6] }, ["B", "A"], { "B" => [4, 5, 6], "A" => [1, 2, 3] } ],
);

# One table in the three shapes.  An undef cell is left out of a row, which is
# the other way a frame can lack it.
sub shapes {
	my $h = shift;
	my $n = 0;
	for (values %$h) { $n = @$_ if @$_ > $n }
	my @rows = map { my $i = $_; +{ map { defined $h->{$_}[$i] ? ($_ => $h->{$_}[$i]) : () } keys %$h } } 0 .. $n - 1;
	return ([ HoA => $h ], [ AoH => \@rows ], [ HoH => { map { ("r$_" => $rows[$_]) } 0 .. $#rows } ]);
}
# the frame in the same shape with only these columns, cell by cell
sub want {
	my ($shape, $d, @cols) = @_;
	return +{ map { ($_ => $d->{$_}) } @cols } if $shape eq 'HoA';
	my $row = sub { my $r = shift; +{ map { exists $r->{$_} ? ($_ => $r->{$_}) : () } @cols } };
	return [ map { $row->($_) } @$d ] if $shape eq 'AoH';
	return +{ map { ($_ => $row->($d->{$_})) } keys %$d };
}
# check(NAME, \%frame, \@columns kept, cfilter's arguments)
sub check {
	my ($name, $h, $cols, @args) = @_;
	for (shapes($h)) {
		my ($shape, $d) = @$_;
		is_deeply(cfilter($d, @args), want($shape, $d, @$cols), "$shape: $name");
	}
}

# ---- Filter(f, df): f by name, by reference and in a sub
{
	no strict 'refs';
	for my $f (qw(sd var mean median sum min max)) {
		my $code = \&{"Stats::LikeR::$f"};
		for my $dir (qw(keep remove)) {
			my $cols = $FILTER{"Z $f $dir"};
			check("$dir => '$f'", \%Z, $cols, $dir => $f);
			check("$dir => 'Stats::LikeR::$f'", \%Z, $cols, $dir => "Stats::LikeR::$f");
			check("$dir => 'main::$f', imported", \%Z, $cols, $dir => "main::$f");
			check("$dir => \\&$f", \%Z, $cols, $dir => $code);
			check("$dir => sub { $f(\$_[0]) }", \%Z, $cols, $dir => sub { $code->($_[0]) });
		}
	}
}
check('sd > 5, na => omit', \%AQ, $FILTER{'AQ sd > 5 omit'}, keep => sub { sd($_[0]) > 5 }, na => 'omit');
check("remove => 'sd', na => omit", \%AQ, $FILTER{'AQ sd omit remove'}, remove => 'sd', na => 'omit');
check('mean > 20, na => omit', \%AQ, $FILTER{'AQ mean > 20 omit'}, keep => sub { mean($_[0]) > 20 }, na => 'omit');
check('length == 12, na => omit', \%AQ, $FILTER{'AQ length == 12 omit'}, keep => sub { @{ $_[0] } == 12 }, na => 'omit');
for my $na ([], [ na => 'keep' ], [ na => undef ]) {
	my $what = !@$na ? 'by default' : defined $na->[1] ? 'na => keep' : 'na => undef';
	check("anyNA, $what", \%AQ, $FILTER{'AQ anyNA keep'}, keep => sub { grep { !defined } @{ $_[0] } }, @$na);
	check("remove anyNA, $what", \%AQ, $FILTER{'AQ anyNA remove'}, remove => sub { grep { !defined } @{ $_[0] } }, @$na);
}

# ---- against => a column, over the complete pairs
{
	my %A = %AQ;
	delete $A{Month};
	for my $ref (qw(Ozone Temp)) {
		for (shapes(\%A)) {
			my ($shape, $d) = @$_;
			my (%r, %n);
			cfilter($d, keep => sub { $r{ $_[2] } = cor($_[0], $_[1]); $n{ $_[2] } = @{ $_[0] }; 1 }, against => $ref);
			is_deeply(\%n, $COR{"$ref n"}, "$shape: complete pairs with $ref");
			is(join(' ', sort keys %r), join(' ', sort keys %A), "$shape: every column is paired with $ref");
			for my $c (sort keys %r) {
				my $e = abs($r{$c} - $COR{$ref}{$c});
				ok($e <= 1e-12, "$shape: cor($c, $ref)") or diag("got $r{$c}, want $COR{$ref}{$c}");
			}
		}
		for my $r (0.3, 0.6) {
			check("|cor| > $r with $ref", \%A, $ABOVE{"$ref $r"}, keep => sub { abs(cor($_[0], $_[1])) > $r }, against => $ref);
		}
	}
	for my $ref (qw(a d)) {
		check("keep => 'cor', against => '$ref'", \%O, $ABOVE{"cor with $ref"}, keep => 'cor', against => $ref);
		check("keep => \\&cor, against => '$ref'", \%O, $ABOVE{"cor with $ref"}, keep => \&cor, against => $ref);
	}
}

# ---- select(df, all_of()), matches(), where()
check('all_of', \%AQ, $SELECT{'all_of'}, keep => [ 'Temp', 'Day' ]);
check('-all_of', \%AQ, $SELECT{'-all_of'}, remove => [ 'Temp', 'Day' ]);
check('all_of(character(0))', \%AQ, $SELECT{'all_of none'}, keep => []);
for my $k (sort grep { /^matches / } keys %SELECT) {
	my $p = substr $k, 8;
	check("keep => qr/$p/", \%AQ, $SELECT{$k}, keep => qr/$p/);
	check("remove => qr/$p/", \%AQ, $SELECT{"-$k"}, remove => qr/$p/);
}
check('where(mean > 10)', \%AQ, $SELECT{'where is mean > 10'}, keep => sub { mean($_[0]) > 10 }, na => 'omit');

# ---- pandas
for (@PANDAS) {
	my ($name, $df, $sel, $exp) = @$_;
	check("pandas $name", $df, [ keys %$exp ], keep => $sel);
	is_deeply(cfilter($df, keep => $sel), $exp, "pandas $name: the frame");
	check("pandas $name, removed", $df, [ grep { !exists $exp->{$_} } keys %$df ], remove => $sel);
}
# the names pandas drops and all_of() refuses
throws_ok { cfilter({ A => [1], B => [2], C => [3], D => [4] }, keep => [ 'A', 'B', 'E' ]) } qr/column 'E' not found in data/, 'test_filter items: a name that is no column dies';
throws_ok { cfilter({ 1 => [ 1, 2, 3 ], 2 => [ 4, 5, 6 ] }, keep => [ 'B', 'A' ]) } qr/column 'B' not found in data/, 'test_filter_different_dtype';
done_testing();
