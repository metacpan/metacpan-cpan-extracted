#!/usr/bin/env perl
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(assign map_cell);

# assign() and map_cell behavior that a mutation run on both halves of assign()
# (the perl in lib/Stats/LikeR.pm, hoa_assign_loop() in LikeR.xs) found no test
# for, with the bugs the run and the reading for it turned up.
#
# PROVENANCE: none of this has a counterpart in R or pandas, whose assign() and
# mutate() take whole columns and never hand a block a row.  The cases their
# suites do have are in t/frame_reshape.R.pandas.t.  Each expectation here
# follows from the documentation of assign() in lib/Stats/LikeR.pm.

BEGIN {
	if (eval { require Test::LeakTrace; 1 }) {
		Test::LeakTrace->import('no_leaks_ok');
	} else {
		*no_leaks_ok = sub (&;$) { SKIP: { skip 'Test::LeakTrace not installed', 1 } };
	}
}

{
	package TiedCell; # a scalar that counts its FETCHes
	our $fetched = 0;
	sub TIESCALAR { my ($class, $v) = @_; return bless { v => $v }, $class }
	sub FETCH     { $fetched++; return $_[0]{v} }
	sub STORE     { $_[0]{v} = $_[1] }
}
{ package TiedColumn; require Tie::Array; our @ISA = 'Tie::StdArray' }
{ package TiedFrame;  require Tie::Hash;  our @ISA = 'Tie::StdHash' }
{
	package Guard; # records what $_ is while it is destroyed
	our @seen;
	sub DESTROY { push @seen, defined $_ ? 'defined' : 'undef' }
}

# The message a block of code dies with, or '' when it does not
sub message(&) {
	my ($code) = @_;
	local $@;
	return eval { $code->(); 1 } ? '' : $@;
}

# The same two-column, three-row frame in each shape. HoH keys sort in row order.
my @shape = qw(AoH HoA HoH tied);
sub frame {
	my ($shape) = @_;
	return [ map { { a => $_, b => 10 * $_ } } 1 .. 3 ] if $shape eq 'AoH';
	return { map { ("r$_" => { a => $_, b => 10 * $_ }) } 1 .. 3 } if $shape eq 'HoH';
	return { a => [1 .. 3], b => [10, 20, 30] } if $shape eq 'HoA';
	tie my %h, 'TiedFrame';
	%h = (a => [1 .. 3], b => [10, 20, 30]);
	return \%h;
}
# One column of such a frame, in row order
sub column {
	my ($df, $name) = @_;
	return [ map { $_->{$name} } @$df ] if ref $df eq 'ARRAY';
	return [ @{ $df->{$name} } ] if ref $df->{$name} eq 'ARRAY';
	return [ map { ref $df->{$_} eq 'HASH' ? $df->{$_}{$name} : 'no column' } sort keys %$df ];
}
# The column names of such a frame
sub names {
	my ($df) = @_;
	my $row = ref $df eq 'ARRAY' ? $df->[0] : ref $df->{r1} eq 'HASH' ? $df->{r1} : $df;
	return join ',', sort keys %$row;
}

# Every shape: values, arguments, order of the pairs
for my $shape (@shape) {
	my $df = frame($shape);
	my (@n, @cell_n, @index, @same);
	my $ret = assign($df,
		c => sub { push @n, scalar @_; push @index, $_[1]; push @same, $_ == $_[0]; $_->{a} + $_->{b} },
		d => [7, 8, 9],
		e => sub { $_->{c} + $_->{d} },
		f => sub { (4, 5, 6) },
		a => map_cell { push @cell_n, scalar @_; $_ = $_[0]{b} + $_[1] },
	);
	is($ret, $df, "$shape: the frame itself is returned");
	is_deeply(column($df, 'c'), [11, 22, 33], "$shape: a value per row");
	is_deeply(column($df, 'd'), [7, 8, 9], "$shape: a ready-made column");
	is_deeply(column($df, 'e'), [18, 30, 42], "$shape: a later pair reads the earlier columns");
	is_deeply(column($df, 'f'), [4, 5, 6], "$shape: a whole column from row 0");
	is_deeply(column($df, 'a'), [10, 21, 32], "$shape: map_cell reads a sibling and the index");
	is_deeply(\@index, [0, 1, 2], "$shape: \$_[1] is the row index");
	is_deeply(\@n, [ ($shape eq 'HoH' ? 3 : 2) x 3 ], "$shape: the number of arguments");
	is_deeply(\@cell_n, \@n, "$shape: ...and of a map_cell's");
	is_deeply([ map { $_ ? 1 : 0 } @same ], [1, 1, 1], "$shape: \$_ and \$_[0] are one row");
	is(names($df), 'a,b,c,d,e,f', "$shape: no other column appears");
}

# The empty list is an undef cell, on row 0 and after it
for my $shape (@shape) {
	my $df = assign(frame($shape), c => sub { $_->{a} == 2 ? 'x' : () }, d => sub { $_->{a} == 2 ? () : 'y' });
	is_deeply(column($df, 'c'), [undef, 'x', undef], "$shape: an empty return on the first and last row");
	is_deeply(column($df, 'd'), ['y', undef, 'y'], "$shape: an empty return on the middle row");
}

# The arguments are the block's own: up to 0.3507 editing $_[2] renamed the row
# for every later pair, whose values were lost, and assigning to $_[0] lost the
# value just computed.
for my $shape (@shape) {
	my $df = frame($shape);
	assign($df,
		c => sub { my $v = $_->{a}; $_[0] = undef; $_[1] = 99; $_[2] = 'gone' if @_ > 2; $v },
		a => map_cell { $_[0] = undef; $_[1] = 99; $_[2] = 'gone' if @_ > 2; $_++ },
		d => sub { $_->{b} },
		e => [1, 2, 3],
	);
	is_deeply(column($df, 'c'), [1, 2, 3], "$shape: a sub that overwrites its arguments keeps its values");
	is_deeply(column($df, 'a'), [2, 3, 4], "$shape: ...and so does map_cell");
	is_deeply(column($df, 'd'), [10, 20, 30], "$shape: ...and the next sub sees the right rows");
	is_deeply(column($df, 'e'), [1, 2, 3], "$shape: ...and so does an array");
	is(names($df), 'a,b,c,d,e', "$shape: ...and no row is renamed");
}
{
	my $df = frame('HoH');
	assign($df, id => sub { $_[2] =~ s/^r//; $_[2] }, d => sub { $_[2] });
	is_deeply(column($df, 'id'), [1, 2, 3], 'HoH: s/// on the row key gives the edited key');
	is_deeply(column($df, 'd'), [qw(r1 r2 r3)], 'HoH: ...and the next pair gets the real one');
	$df = frame('HoH');
	assign($df, a => map_cell { $_[2] =~ s/^r//; $_ = $_[2] }, d => map_cell { die }, e => sub { $_[2] });
	is_deeply(column($df, 'a'), [1, 2, 3], 'HoH map_cell: s/// on the row key');
	is_deeply(column($df, 'e'), [qw(r1 r2 r3)], 'HoH map_cell: ...and the next pair gets the real one');
}

# A key the block adds to a HoA's view is gone on the next row.  Up to 0.3507 it
# stayed when the block also deleted one, since only the number of keys was
# compared, and it always stayed under map_cell on a tied frame.
for my $shape (qw(HoA tied)) {
	my $block = sub {
		my ($row) = @_;
		my $keys = join ',', sort keys %$row;
		delete $row->{b};
		$row->{new} = 1;
		$row->{new2} = 1 if $_[1] == 1; # one more key than was deleted
		return $keys;
	};
	my $df = assign(frame($shape), c => $block);
	is_deeply($df->{c}, [('a,b') x 3], "$shape: a sub that swaps a key sees the frame's keys on every row");
	my @keys;
	$df = assign(frame($shape), a => map_cell { push @keys, $block->(@_) });
	is_deeply(\@keys, [('a,b') x 3], "$shape: ...and so does map_cell");
	is_deeply($df, frame($shape), "$shape: ...and the frame keeps its columns");
	$df = assign(frame($shape), c => sub { my $n = keys %$_; %$_ = (); $n });
	is_deeply($df->{c}, [2, 2, 2], "$shape: a block may empty the view");
}

# next and last leave the block for a loop outside it.  On a HoA that loop is on
# the far side of a C function, and up to 0.3507 perl crashed there.
{
	no warnings 'exiting';
	for my $case (
		[ 'next in a sub',      c => sub { next if $_->{a} == 2; 5 } ],
		[ 'last in a sub',      c => sub { last if $_->{a} == 2; 5 } ],
		[ 'next in a map_cell', a => map_cell { next if $_ == 2; $_ = 5 } ],
		[ 'last in a map_cell', a => map_cell { last if $_ == 2; $_ = 5 } ],
	) {
		my ($what, @pair) = @$case;
		my ($word) = $what =~ /^(\w+)/;
		my $df = frame('HoA');
		my $rounds = 0;
		my $died = '';
		for my $round (1, 2) {
			$died = message { assign($df, @pair) };
			$rounds++;
		}
		like($died, qr/^Can't "$word" outside a loop block at /, "HoA: $what dies");
		is($rounds, 2, "HoA: ...and leaves the caller's own loop alone ($what)");
		is(names($df), 'a,b', "HoA: ...and stores no column ($what)");
	}
	my $df = assign(frame('HoA'), c => sub { my $s = 0; for my $j (1 .. 5) { next if $j == 2; last if $j == 4; $s += $j } $s });
	is_deeply($df->{c}, [4, 4, 4], 'HoA: next and last work in a loop of the block');
	$df = frame('AoH');
	assign($df, a => map_cell { next if $_ == 2; $_ = 5 });
	is_deeply(column($df, 'a'), [5, 2, 5], 'AoH: next in a map_cell leaves that cell');
}

# eval, caller and a nested assign() inside the block
{
	my $df = assign(frame('HoA'), c => sub {
		my $inner = assign({ z => [5, 6] }, w => sub { $_->{z} * 2 });
		my $e = eval { die "inner\n"; 1 } ? '' : $@;
		$_->{a} + $inner->{w}[1] . $e;
	});
	is_deeply($df->{c}, [ map { $_ + 12 . "inner\n" } 1 .. 3 ], 'HoA: a nested assign() and an eval leave $_ as it was');
	my @file;
	assign(frame('HoA'), c => sub { my $f = 0; while (my @c = caller($f)) { push @file, $c[1]; $f++ } 1 });
	ok((grep { $_ eq __FILE__ } @file), 'HoA: caller() in the block reaches the script');
}

# $_ is the caller's again afterwards, however the call ends
for my $shape (@shape) {
	local $_ = 'mine';
	assign(frame($shape), c => sub { $_ = 5; 1 }, a => map_cell { $_ = 6 }, d => [1, 2, 3]);
	is($_, 'mine', "$shape: \$_ is restored");
	message { assign(frame($shape), c => sub { die "x\n" }) };
	is($_, 'mine', "$shape: \$_ is restored after a sub dies");
	message { assign(frame($shape), a => map_cell { die "x\n" }) };
	is($_, 'mine', "$shape: \$_ is restored after a map_cell dies");
}

# A DESTROY that runs between two rows sees no row in $_. Up to 0.3507 $_ was a
# freed scalar there.
for my $case (
	[ 'a sub',      c => sub { $_[0]{g} = bless {}, 'Guard'; 1 } ],
	[ 'a map_cell', a => map_cell { $_[0]{g} = bless {}, 'Guard'; $_++ } ],
) {
	my ($what, @pair) = @$case;
	@Guard::seen = ();
	assign(frame('HoA'), @pair);
	# the last object goes with the view, once $_ is already the caller's undef one
	local $_;
	is_deeply(\@Guard::seen, [('undef') x 3], "HoA: an object $what leaves in the view is destroyed with \$_ idle");
}
{
	my $df = { a => [ map { bless {}, 'Guard' } 1 .. 3 ], b => [1 .. 3] };
	@Guard::seen = ();
	assign($df, a => map_cell { @{ $df->{a} } = () if $_[1] == 1; ref $_ or die });
	is(scalar(@Guard::seen), 3, 'HoA map_cell: a column emptied by its own block frees every cell once');
	is_deeply($df, { a => [], b => [1 .. 3] }, 'HoA map_cell: ...and stays empty');
}

# A blessed array is an entry, not a column. Up to 0.3507 the row view showed
# its elements.
for my $tied (0, 1) {
	my %h;
	tie %h, 'TiedFrame' if $tied;
	%h = (a => [1, 2], o => bless([7, 8, 9], 'Obj'), s => 'k', u => undef);
	my $what = $tied ? 'tied' : 'HoA';
	assign(\%h, c => sub { ref $_->{o} }, d => sub { $_->{o}[2] . $_->{s} . (defined $_->{u} ? 1 : 0) });
	is_deeply($h{c}, [('Obj') x 2], "$what: a blessed array is passed through whole");
	is_deeply($h{d}, [('9k0') x 2], "$what: ...and does not add rows");
	my @see;
	assign(\%h, a => map_cell { push @see, ref($_[0]{o}) . $_[0]{s} });
	is_deeply(\@see, ['Objk', 'Objk'], "$what: ...and map_cell sees it too");
	like(message { assign(\%h, o => map_cell { 1 }) }, qr/^assign: map_cell target column 'o' must already exist as an ARRAY ref\n\z/,
		"$what: ...and it is no map_cell target");
}

# Whether a tied cell is undef is what FETCH says. Up to 0.3507 a HoA's map_cell
# went by what the scalar held before it was tied or last read.
{
	my @col = (1, undef, 3, 4);
	tie $col[1], 'TiedCell', 7;
	tie $col[2], 'TiedCell', undef;
	my @ran;
	assign({ a => \@col }, a => map_cell { push @ran, $_[1]; $_ *= 10 });
	is_deeply(\@ran, [0, 1, 3], 'HoA map_cell: a tied cell is skipped when its FETCH gives undef, and only then');
	is(tied($col[1])->{v}, 70, 'HoA map_cell: ...and is stored through the tie');
	is($col[0], 10, 'HoA map_cell: ...as its plain neighbor is');
	ok(!defined tied($col[2])->{v}, 'HoA map_cell: ...and the undef one is not stored to');
	{
		package EmptyingCell;
		sub TIESCALAR { my ($class, $col) = @_; return bless { col => $col }, $class }
		sub FETCH     { @{ $_[0]{col} } = (); return 5 }
		sub STORE     { }
	}
	my @gone = (1, 2, 3);
	tie $gone[0], 'EmptyingCell', \@gone;
	my $ran = 0;
	is(message { assign({ a => \@gone }, a => map_cell { $ran++ }) }, '', 'HoA map_cell: a FETCH that empties the column is survived');
	ok($ran <= 1, 'HoA map_cell: ...and its other cells are gone');
}

# Missing cells
{
	my @sparse = (1);
	$sparse[3] = 4; # 1 and 2 are holes
	my @ran;
	my $df = { a => \@sparse, b => [1 .. 5] };
	assign($df, a => map_cell { push @ran, $_[1]; $_ *= 2 });
	is_deeply(\@ran, [0, 3], 'HoA map_cell: holes and rows past the end are skipped');
	is(scalar(@sparse), 4, 'HoA map_cell: ...without growing the column');
	ok(!exists $sparse[1], 'HoA map_cell: ...or filling the holes');
	assign($df, c => sub { $_->{a} = 9 unless defined $_->{a}; $_->{a} });
	is_deeply($df->{c}, [2, 9, 9, 8, 9], 'HoA: a missing cell of the view can be written');
	ok(!exists $sparse[1] && @sparse == 4, 'HoA: ...and the write is dropped');
}
is_deeply(assign({ a => [1, 2] }, a => map_cell { $_ = undef if $_ == 1 }), { a => [undef, 2] }, 'HoA map_cell: a cell may be set to undef');
is_deeply(assign([ { a => 1 }, { a => 2 } ], a => map_cell { $_ = undef if $_ == 1 }), [ { a => undef }, { a => 2 } ], 'AoH map_cell: a cell may be set to undef');
is_deeply(assign([ { b => 1 }, { a => 0 }, { a => '' } ], a => map_cell { $_ = 'x' }), [ { b => 1 }, { a => 'x' }, { a => 'x' } ],
	'AoH map_cell: 0 and the empty string are not missing');
is_deeply(assign({ a => [0, '', undef] }, a => map_cell { $_ = 'x' }), { a => ['x', 'x', undef] },
	'HoA map_cell: 0 and the empty string are not missing');

# Read-only cells are edited as copies
{
	my $df = { a => [1, 2, 3], b => [4, 5, 6] };
	Internals::SvREADONLY($df->{a}[$_], 1) for 0, 2;
	my @sib;
	assign($df, a => map_cell { $_ .= 'x'; push @sib, $_[0]{b} });
	is_deeply($df->{a}, [qw(1x 2x 3x)], 'HoA map_cell: read-only cells among others');
	is_deeply(\@sib, [4, 5, 6], 'HoA map_cell: ...with the row still in view');
	$df = { a => [1, 2] };
	Internals::SvREADONLY($df->{a}[0], 1);
	assign($df, c => sub { $_->{a} });
	is_deeply($df->{c}, [1, 2], 'HoA: a result copied from a read-only cell');
	$df->{c}[0]++;
	is($df->{c}[0], 2, 'HoA: ...is not read-only itself');
}

# The row count of a HoA is its longest column, whichever that is
for my $long (qw(a b c d e)) {
	for my $tied (0, 1) {
		my %h;
		tie %h, 'TiedFrame' if $tied;
		%h = map { ($_ => [1, 2]) } qw(a b c d e);
		$h{$long} = [1 .. 4];
		my @row;
		assign(\%h, z => sub { push @row, join '', map { defined $_ ? $_ : '-' } @{$_}{qw(a b c d e)}; scalar @row });
		is_deeply($h{z}, [1 .. 4], ($tied ? 'tied' : 'HoA') . ": $long is the longest column");
		is($row[3], join('', map { $_ eq $long ? 4 : '-' } qw(a b c d e)), '...and the others are undef in its last row');
	}
}

# Column names: UTF-8, empty, and as wide as a view that has to rehash
{
	my $name = "\x{394}G";
	my $df = assign({ $name => [1, 2], '' => [3, 4] }, "\x{e9}" => sub { $_->{$name} + $_->{''} }, $name => map_cell { $_ *= -1 });
	is_deeply($df, { $name => [-1, -2], '' => [3, 4], "\x{e9}" => [4, 6] }, 'HoA: UTF-8, Latin-1 and empty column names');
	my %wide = map { ("c$_" => [$_, 2 * $_]) } 1 .. 200;
	assign(\%wide, sum => sub { my $s = 0; $s += $_ for values %$_; $s });
	is_deeply($wide{sum}, [20100, 40200], 'HoA: 200 columns');
}

# Columns replaced or deleted by the block
{
	my $df = frame('HoA');
	assign($df, c => sub { delete $df->{b}; $_->{b} });
	is_deeply($df, { a => [1, 2, 3], c => [10, 20, 30] }, 'HoA: a column the block deletes from the frame is read to the end');
	$df = frame('HoA');
	my $old = $df->{a};
	assign($df, a => map_cell { $df->{a} = 'x'; $_ *= 2 });
	is_deeply($old, [2, 4, 6], 'HoA map_cell: a target the block replaces is edited to the end');
	$df = { a => [1, 2], s => 'k' };
	assign($df, c => sub { delete $df->{s}; $_->{s} });
	is_deeply($df, { a => [1, 2], c => ['k', 'k'] }, 'HoA: ...and so is a scalar entry');
}

# A map_cell target an earlier pair's block took away
for my $case ([ deleted => sub { delete $_[0]{a} } ], [ 'a hash' => sub { $_[0]{a} = {} } ], [ 'a string' => sub { $_[0]{a} = 'x' } ]) {
	my ($what, $change) = @$case;
	my $df = frame('HoA');
	like(message { assign($df, c => sub { $change->($df); 1 }, a => map_cell { 1 }) },
		qr/^assign: map_cell target column 'a' is no longer an ARRAY ref at /, "HoA map_cell: a target that is now $what");
	is(names($df), $what eq 'deleted' ? 'b,c' : 'a,b,c', 'HoA map_cell: ...is not made again');
}

# A block that grows perl's argument stack, which moves it
{
	my @big = (1 .. 50_000);
	my $df = assign({ a => [1 .. 3] }, a => map_cell { my $n = () = map { ($_, $_) } @big; $_ += $n });
	is_deeply($df->{a}, [ map { $_ + 100_000 } 1 .. 3 ], 'HoA map_cell: a block that grows the stack');
}

# A constant sub returns its own read-only scalar, not a copy
{
	use constant FIVE => 5;
	use constant LIST => (7, 8, 9);
	for my $shape (@shape) {
		my $df = assign(frame($shape), c => \&FIVE, d => \&LIST);
		is(message { assign($df, x => sub { $_->{c} += $_[1]; $_->{d} += 1; 1 }) }, '', "$shape: cells from a constant sub can be written");
		is_deeply([ column($df, 'c'), column($df, 'd') ], $shape eq 'tied' ? [ [5, 5, 5], [7, 8, 9] ] : [ [5, 6, 7], [8, 9, 10] ], "$shape: ...one at a time");
		is_deeply([ FIVE, LIST ], [5, 7, 8, 9], "$shape: ...and the constants stay");
	}
}

# Every shape's map_cell goes on past an undef cell
for my $shape (@shape) {
	my $df = assign(frame($shape), a => [1, undef, 3]);
	assign($df, a => map_cell { $_ *= 2 });
	is_deeply(column($df, 'a'), [2, undef, 6], "$shape map_cell: an undef cell between two others");
}

# Results are copies
for my $shape (@shape) {
	my $shared = 5;
	my @given = (1, 2, 3);
	my $df = assign(frame($shape), c => sub { $_->{a} }, d => \@given, e => sub { $shared });
	assign($df, a => map_cell { $_ = 0 }, d => map_cell { $_ = 0 }, e => map_cell { $_++ });
	is_deeply(column($df, 'c'), [1, 2, 3], "$shape: a returned cell is copied");
	is_deeply(\@given, [1, 2, 3], "$shape: a ready-made column is copied");
	is($shared, 5, "$shape: a returned variable is copied");
	is_deeply(column($df, 'e'), [6, 6, 6], "$shape: ...once per row");
}
{
	my $df = assign(frame('HoA'), c => sub { @{ $_[1] ? [] : [ map { $_ } 7, 8, 9 ] } });
	is_deeply($df->{c}, [7, 8, 9], 'HoA: a whole column stops after row 0');
	my @all = (1, 2, 3);
	$df = assign(frame('HoA'), c => sub { @all });
	$df->{c}[0] = 'x';
	is($all[0], 1, 'HoA: a whole column is copied from the array returned');
	# long enough to grow perl's argument stack inside the block
	my @big = (1 .. 5000);
	is_deeply(assign({ a => [@big] }, c => sub { @big })->{c}, \@big, 'HoA: a whole column of 5000');
	is_deeply(assign({ a => [@big] }, c => sub { $_->{a} + 1 })->{c}, [2 .. 5001], 'HoA: 5000 rows');
}

# No rows
is_deeply(assign([], a => sub { die }, b => [], c => map_cell { die }), [], 'AoH with no rows');
is_deeply(assign({ a => [] }, b => sub { die }, c => [], a => map_cell { die }), { a => [], b => [], c => [] }, 'HoA with no rows');
{
	tie my %h, 'TiedFrame';
	%h = (a => []);
	assign(\%h, b => sub { die }, c => [], a => map_cell { die });
	is_deeply({ %h }, { a => [], b => [], c => [] }, 'tied HoA with no rows');
}
is_deeply(assign({}, a => sub { die }, b => [], a => map_cell { die }), { a => [], b => [] }, 'an empty hash given a sub first');
is_deeply(assign({}, a => [1, 2], b => sub { $_->{a} }, a => map_cell { $_++ }), { a => [2, 3], b => [1, 2] }, 'an empty hash given an array first');
is_deeply(assign({}), {}, 'an empty hash and no pairs');
# with no pair there is nothing to write, and the rows are not looked at
is_deeply(assign([ 1, { a => 1 } ]), [ 1, { a => 1 } ], 'AoH and no pairs');
is_deeply(assign({ r => { a => 1 }, s => 1 }), { r => { a => 1 }, s => 1 }, 'HoH and no pairs');

# One row
for my $case ([ AoH => [ { a => 1 } ] ], [ HoA => { a => [1] } ], [ HoH => { r1 => { a => 1 } } ]) {
	my ($shape, $df) = @$case;
	assign($df, b => sub { 5 }, c => sub { [ 1, 2 ] }, d => [6]);
	is_deeply([ map { column($df, $_)->[0] } qw(b c d) ], [ 5, [ 1, 2 ], 6 ], "$shape: one row");
	like(message { assign($df, e => sub { (1, 2) }) }, qr/^assign: column 'e' produced 2 values but data frame has 1 rows at /, "$shape: one row, two values");
}

# Messages.  Each is checked alone, and the frame has to be as it was, although
# a good pair came first.
for my $shape (@shape) {
	my @good = (a => [0, 0, 0]);
	my %bad = (
		'an odd list'     => [ [ @good, 'c' ], qr/^assign: error: expected an even list of \(name => value\) pairs$/m ],
		'an undef name'   => [ [ @good, undef, [1, 2, 3] ], qr/^assign: error: a column name is undefined$/m ],
		'an undef name for a map_cell' => [ [ @good, undef, map_cell { 1 } ], qr/^assign: error: a column name is undefined$/m ],
		'a plain value after a map_cell' => [ [ @good, a => map_cell { 1 }, c => 5 ], qr/^assign: error: value for 'c' must be a CODE or ARRAY ref$/m ],
		'a plain value'   => [ [ @good, c => 5 ], qr/^assign: error: value for 'c' must be a CODE or ARRAY ref$/m ],
		'an undef value'  => [ [ @good, c => undef ], qr/^assign: error: value for 'c' must be a CODE or ARRAY ref$/m ],
		'a hash value'    => [ [ @good, c => {} ], qr/^assign: error: value for 'c' must be a CODE or ARRAY ref$/m ],
		'a short column'  => [ [ @good, c => [1, 2] ], qr/^assign: column 'c' has 2 values but data frame has 3 rows at /m ],
		'a long column'   => [ [ @good, c => [1 .. 4] ], qr/^assign: column 'c' has 4 values but data frame has 3 rows at /m ],
		'an empty column' => [ [ @good, c => [] ], qr/^assign: column 'c' has 0 values but data frame has 3 rows at /m ],
	);
	for my $what (sort keys %bad) {
		my ($pairs, $want) = @{ $bad{$what} };
		my $df = frame($shape);
		like(message { assign($df, @$pairs) }, $want, "$shape: $what");
		is_deeply($df, frame($shape), "$shape: ...before anything is written ($what)");
	}
	my $df = frame($shape);
	like(message { assign($df, c => sub { (1) x 2 }) }, qr/^assign: column 'c' produced 2 values but data frame has 3 rows at /, "$shape: a sub's short column");
	like(message { assign($df, c => sub { (1) x 4 }) }, qr/^assign: column 'c' produced 4 values but data frame has 3 rows at /, "$shape: a sub's long column");
	is(names($df), 'a,b', "$shape: ...neither of which is stored");
	for my $row (1, 2) {
		for my $count (2, 3) {
			like(message { assign(frame($shape), c => sub { (1) x ($_[1] == $row ? $count : 1) }) },
				qr/^assign: 'c' returned $count values for row $row; a per-row coderef must return one value per row \(a whole-column list is told apart on row 0\) at /,
				"$shape: a list of $count from row $row");
		}
	}
	is(message { assign(frame($shape), c => sub { die "mine\n" }) }, "mine\n", "$shape: a sub's own message");
	is(message { assign(frame($shape), a => map_cell { die "mine\n" }) }, "mine\n", "$shape: a map_cell's own message");
}
for my $shape (qw(HoA tied)) {
	my $df = frame($shape);
	like(message { assign($df, a => [0, 0, 0], zz => map_cell { 1 }) }, qr/^assign: map_cell target column 'zz' must already exist as an ARRAY ref\n\z/, "$shape: map_cell on no column");
	is_deeply($df, frame($shape), "$shape: ...before anything is written");
	assign($df, c => sub { 4 }, c => map_cell { $_++ }, d => [1, 2, 3], d => map_cell { $_++ });
	is_deeply([ $df->{c}, $df->{d} ], [ [5, 5, 5], [2, 3, 4] ], "$shape: map_cell on columns made by a sub and an array");
}
for my $shape (qw(AoH HoH)) {
	is_deeply(assign(frame($shape), zz => map_cell { die }), frame($shape), "$shape: map_cell on no column runs on nothing");
}
for my $case (
	[ 'undef',                undef,                       qr/^assign: error: first argument is undefined$/m ],
	[ 'a string',             'x',                         qr/^assign: error: first argument must be a data frame \(AoH arrayref or HoA\/HoH hashref\)$/m ],
	[ 'a code ref',           sub { 1 },                   qr/^assign: error: data frame must be an arrayref \(AoH\) or hashref \(HoA\/HoH\)$/m ],
	[ 'an object',            bless({ a => [1] }, 'Obj'),  qr/^assign: error: data frame must be an arrayref \(AoH\) or hashref \(HoA\/HoH\)$/m ],
	[ 'arrays and hashes',    { a => [1], b => {} },       qr/^assign: hashref mixes array and hash values \(ambiguous HoA\/HoH\) at / ],
	[ 'only scalars',         { a => 1, b => undef },      qr/^assign: hashref holds no ARRAY \(HoA\) or HASH \(HoH\) values at / ],
	[ 'a bad first AoH row',  [ 1, { a => 1 } ],           qr/^assign: row 0 is not a hashref at / ],
	[ 'a bad last AoH row',   [ { a => 1 }, {}, [] ],      qr/^assign: row 2 is not a hashref at / ],
	[ 'an undef AoH row',     [ { a => 1 }, undef, {} ],   qr/^assign: row 1 is not a hashref at / ],
	[ 'two bad HoH rows',     { a => {}, b => 1, c => {}, d => undef }, qr/^assign: row 'b' is not a hashref at / ],
	[ 'many bad HoH rows',    { map { ($_ => $_ eq 'a' ? {} : 1) } 'a' .. 'z' }, qr/^assign: row 'b' is not a hashref at / ],
	[ 'a HoH row of another kind', { a => {}, b => \1 },  qr/^assign: row 'b' is not a hashref at / ],
	[ 'an undef HoH row',     { a => {}, b => undef },     qr/^assign: row 'b' is not a hashref at / ],
) {
	my ($what, $df, $want) = @$case;
	like(message { assign($df, c => sub { 1 }) }, $want, "message for $what");
}
like(message { &map_cell('x') }, qr/^map_cell: error: expects a code block$/m, 'map_cell of a string');

# Leaks on the paths above
SKIP: {
	skip 'Devel::Cover holds SVs', 9 if $INC{'Devel/Cover.pm'};
	my $swap = sub { delete $_->{b}; $_->{new} = [1]; 1 };
	no_leaks_ok { assign(frame('HoA'), c => $swap) } 'no leak: a key swapped in the view';
	no_leaks_ok { assign(frame('HoA'), a => map_cell { $_[0]{new} = [1]; delete $_[0]{b} }) } 'no leak: ...under map_cell';
	no_leaks_ok { assign(frame('HoH'), c => sub { $_[2] .= 'x'; $_[0] = 1; 1 }) } 'no leak: overwritten arguments';
	no_leaks_ok { assign({ a => [1, 2], o => bless([1], 'Obj'), s => 'k' }, c => sub { $_ = 1; 1 }) } 'no leak: entries that are not columns';
	no_leaks_ok {
		my @col = (1, undef, 3);
		tie $col[1], 'TiedCell', 7;
		tie $col[2], 'TiedCell', undef;
		assign({ a => \@col }, a => map_cell { $_++ });
	} 'no leak: tied cells, one of them undef';
	no_leaks_ok { my $e = message { assign(frame('HoA'), a => map_cell { die "x\n" if $_[1] }) } } 'no leak: a map_cell that dies';
	no_leaks_ok {
		my $df = { a => [1, 2] };
		Internals::SvREADONLY($df->{a}[0], 1);
		my $e = message { assign($df, a => map_cell { die "x\n" }) };
	} 'no leak: ...on a read-only cell';
	no_leaks_ok { my $df = frame('HoA'); assign($df, c => sub { (1, 2, 3) }, a => map_cell { @{ $df->{a} } = () }) } 'no leak: a whole column, and a column emptied by its block';
	no_leaks_ok { no warnings 'exiting'; my $e = message { assign(frame('HoA'), c => sub { next }) } } 'no leak: next in a sub';
}

SKIP: {	# the four buffers of a HoA pass are freed: 400 pairs on 5000 columns
	skip 'no /proc/self/statm to read the resident size from', 1 unless -r '/proc/self/statm';
	skip 'AddressSanitizer\'s quarantine grows RSS whether or not memory leaks', 1
		if do { open my $f, '<', '/proc/self/maps'; $f && grep { /lib(?:clang_rt\.)?asan/ } <$f> };
	my $rss = sub { open my $f, '<', '/proc/self/statm' or return 0; return (split ' ', scalar <$f>)[1] };
	# The smallest buffer has 4 bytes a column, so 8 MB when it alone is not
	# freed; no growth was measured when all are.  4 MB allows for allocator
	# noise.  The undef cell keeps the row view, which is not under test, unbuilt.
	my %wide = (a => [undef], map { ("s$_" => 1) } 1 .. 5000);
	my $cell = map_cell { 1 };
	assign(\%wide, (a => $cell) x 20); # let the allocator settle
	my $before = $rss->();
	assign(\%wide, (a => $cell) x 400);
	my $grown_mb = ($rss->() - $before) * 4096 / 2**20;
	cmp_ok($grown_mb, '<', 4, sprintf 'RSS grew by %.1f MB over 400 passes, not 8 or more', $grown_mb);
}

done_testing();
