#!/usr/bin/env perl
# A tied cell or row whose FETCH reshapes or frees the row, column or frame
# being read, found by a review of LikeR.xs on 2026-12-06, after 0.3503
# shipped, by running every frame function over frames whose FETCH empties,
# replaces, clears, shifts or grows its container, or dies, under
# AddressSanitizer and the 5.44.0-debug perl; fixed for the release after
# 0.3503.  Each case read freed or out-of-bounds memory, or leaked; the symptom
# of each is given with it.
#
# 1. transpose() of an AoA re-read a row's block after a cell's FETCH but not
#    its length, so a FETCH that shift()ed the row read its last cell from one
#    slot past the block (AddressSanitizer: heap-buffer-overflow), and one that
#    replaced the row in the frame freed the row whose other cells were still
#    to be read (a segfault).
# 2. filter() of a HoA into a HoA read each column's block once, so a FETCH
#    that pushed onto the column read the rest of it from the freed block
#    (heap-use-after-free), and set the result's fill only after the loop, so a
#    FETCH that died leaked every copy made so far.  It also held the columns
#    only after collecting them all, so a tied column whose FETCH emptied the
#    frame freed the columns taken before it, which were then released twice
#    ("Attempt to free unreferenced scalar", then a segfault).
# 3. filter() of an AoH into a HoA, and of an AoA into an AoH, borrowed the row
#    across its cells' FETCHes, so one that emptied the frame freed the row:
#    the 5.44.0-debug perl aborts with "Assertion `SvTYPE(hv) == SVt_PVHV'
#    failed", and a normal perl read the rest of the row as undef.
# 4. filter() keeping an AoH's or AoA's rows set the result's fill only after
#    the loop, so a frame element's get magic that died on the second pass
#    leaked a reference to every row kept before it.
# 5. csort() of a HoA did not hold its columns while it read the sort keys, so
#    a FETCH that emptied the frame freed them (a segfault).
# 6. drop_duplicates() of a HoA did not hold its columns, and of an AoH or AoA
#    its row, so a FETCH that emptied the frame freed them (heap-use-after-free
#    on a HoA).
# 7. write_table() kept a pointer into each string cell's buffer until the
#    record was written, so a later cell's FETCH that emptied the row freed the
#    text it then wrote (heap-use-after-free).
# 8. lm() (and every formula reader), col2col(): a cell was read back through
#    its slot after its own FETCH, which could have grown the column (a freed
#    block) or cleared it (a NULL); lm() segfaulted on both.  col2col() also
#    took an AoH's or HoH's rows without holding them, so a tied row whose
#    FETCH emptied the frame freed the rows taken before it (a 10**15-byte
#    allocation from a freed hash's count).  lm(), glm() and predict() took an
#    AoH's or HoH's rows without holding them, so a cell's FETCH that emptied
#    the frame freed them: the 5.44.0-debug perl aborts with "Assertion `!hv
#    || SvTYPE(hv) == SVt_PVHV' failed".
# 9. summary() of an AoA or HoA read each series twice, so a tied series whose
#    first FETCH emptied the frame handed its XS reader an undef, which it
#    dereferenced as an array (a segfault).
#
# The cases are this module's own: R and pandas have no tied cells.  Cases 1,
# 2, 6, 7 and 8 are caught by a plain build only when the stale read happens to
# fault; run this file under AddressSanitizer (build with
# -fsanitize=address, then LD_PRELOAD=$(gcc -print-file-name=libasan.so)
# ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1) to see them every
# time.  The rest fail on any perl without the fix.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(transpose filter col csort drop_duplicates write_table read_table lm glm predict col2col cor summary);
use File::Temp 'tempdir';
use Config;

# Before perl 5.18, mg_get() did not hold the scalar whose magic it ran, so a
# FETCH that clears the container a cell sits in frees the cell, and the value
# it returns is lost: plain perl reads `$x[1]` as undef there too (5.10.1,
# 5.12.5 and 5.16.3 do; 5.18.4 reads the value).  Where a case reads such a
# cell, what it expects of the value is keyed on this.
my $cell_survives = $] >= 5.018;
# Before 5.14, mg_get() ends by calling SvOK_off() on a scalar whose FETCH left
# it holding the last reference (mg.c line 258 in 5.10.1, 265 in 5.12.2 and
# 5.12.5), and on a perl built with -DDEBUGGING SvOK_off() asserts that the
# scalar is not a reference.  So when the value such a cell returns is a
# reference, a DEBUGGING perl aborts with "Perl_mg_get: Assertion `!SvROK(sv) ||
# !SvRV(sv)' failed".  It is perl's own read that aborts: plain perl
# `my $v = $h{k}` does the same on 5.12.5 built with -DDEBUGGING, while an
# ordinary build reads undef (and leaks the referent).  0.3505 aborted this way
# on a smoker's perl 5.12.2 built with -DDEBUGGING; the cases below that read a
# tied row or column, whose FETCH frees it, are skipped there.
my $ref_cell_aborts = $] < 5.014 && $Config{ccflags} =~ /-DDEBUGGING\b/;
my $ref_cell_why = 'a tied row or column whose FETCH frees it aborts perl before 5.14 under -DDEBUGGING';

# A tied scalar whose first FETCH runs $code, and every FETCH returns $value.
{
	package OnceThen;
	sub TIESCALAR { my ($class, $value, $code) = @_; return bless { v => $value, code => $code }, $class }
	sub FETCH {
		my $self = shift;
		if (my $code = delete $self->{code}) { $code->() }
		return $self->{v};
	}
	sub STORE { $_[0]{v} = $_[1] }
}
# A tied scalar whose FETCH returns $value $ok times, and dies after that.
{
	package DiesAfter;
	sub TIESCALAR { my ($class, $value, $ok) = @_; return bless { v => $value, ok => $ok }, $class }
	sub FETCH {
		my $self = shift;
		die "FETCH died\n" if $self->{ok}-- <= 0;
		return $self->{v};
	}
	sub STORE {}
}

# 1. transpose() of an AoA
{
	# [1.5, 3, 4.5, 6] is allocated four slots exactly, so the old read of
	# index 3 after the shift() was past the block
	my $aoa = [[1, 2, 3, 4], [1.5, 3, 4.5, 6], [5, 6, 7, 8]];
	my $row = $aoa->[1];
	tie $row->[1], 'OnceThen', 42, sub { shift @$row };
	my $t;
	lives_ok { $t = transpose($aoa) } 'transpose: a FETCH that shifts its row does not read past it';
	is_deeply([map { $_->[1] } @$t], [1.5, 42, 6, undef],
		'transpose: the rest of the row is read as the row now stands, and past its end as undef');
}
{
	my $aoa = [[1, 2, 3, 4], [1.5, 3, 4.5, 6], [5, 6, 7, 8]];
	tie $aoa->[1][1], 'OnceThen', 42, sub { $aoa->[1] = [0, 0, 0, 0] };
	my $t;
	lives_ok { $t = transpose($aoa) } 'transpose: a FETCH that replaces its row does not read a freed row';
	is_deeply([map { $_->[1] } @$t], [1.5, 42, 4.5, 6], 'transpose: the rest of the row is the row being read');
	is_deeply([map { $_->[2] } @$t], [5, 6, 7, 8], 'transpose: and the rows after it are untouched');
}
no_leaks_ok {
	my $aoa = [[1, 2, 3, 4], [1.5, 3, 4.5, 6], [5, 6, 7, 8]];
	tie $aoa->[1][1], 'OnceThen', 42, sub { @$aoa = () };
	eval { transpose($aoa) };
} 'transpose: a FETCH that empties the frame leaks nothing';

# 2. filter() of a HoA into a HoA
{
	my @x = map { $_ * 10 } 1 .. 8;
	tie $x[2], 'OnceThen', 7, sub { push @x, (0) x 100_000 };
	my $r;
	lives_ok { $r = filter({ y => [1 .. 8], x => \@x }, col('y') > 0) }
		'filter HoA: a FETCH that grows the column does not read the old block';
	is_deeply($r->{x}, [10, 20, 7, 40, 50, 60, 70, 80], 'filter HoA: and the cells come out as they are');
}
{
	my @x = map { $_ * 10 } 1 .. 8;
	tie $x[2], 'OnceThen', 7, sub { @x = () };
	my $r;
	lives_ok { $r = filter({ y => [1 .. 8], x => \@x }, col('y') > 0) }
		'filter HoA: a FETCH that empties the column does not read freed cells';
	is_deeply($r->{x}, [10, 20, $cell_survives ? 7 : undef, (undef) x 5], 'filter HoA: the cells it took read as undef');
}
no_leaks_ok {
	my @x = map { $_ * 10 } 1 .. 8;
	tie $x[5], 'DiesAfter', 7, 0;
	eval { filter({ y => [1 .. 8], x => \@x }, col('y') > 0) };
} 'filter HoA: a FETCH that dies leaks none of the copies made before it';

# 3. filter() of an AoH into a HoA, and of an AoA into an AoH
{
	my @cols = ('a' .. 'z');
	my $aoh = [map { my $i = $_; +{ map { $_ => $i } @cols } } 1 .. 3];
	# every cell of row 0 but the predicate's, so whichever is copied first empties the frame
	my $done = 0;
	for my $c (grep { $_ ne 'b' } @cols) {
		tie $aoh->[0]{$c}, 'OnceThen', 7, sub { @$aoh = () unless $done++ };
	}
	my $r;
	lives_ok { $r = filter($aoh, col('b') > 0, output_type => 'hoa') }
		'filter AoH -> HoA: a FETCH that empties the frame does not read a freed row';
	is_deeply([map { $r->{$_}[0] } @cols], [map { $_ eq 'b' ? 1 : 7 } @cols],
		'filter AoH -> HoA: the rest of the row is the row being read');
	is_deeply([map { $r->{b}[$_] } 1, 2], [undef, undef], 'filter AoH -> HoA: the rows emptied away read as undef');
}
{
	my $aoa = [map { [($_) x 6] } 1 .. 3];
	my $done = 0;
	tie $aoa->[0][$_], 'OnceThen', 7, sub { @$aoa = () unless $done++ } for 1 .. 5;
	my $r;
	lives_ok { $r = filter($aoa, col(0) > 0, output_type => 'aoh') }
		'filter AoA -> AoH: a FETCH that empties the frame does not read a freed row';
	is_deeply($r->[0], { 0 => 1, map { $_ => 7 } 1 .. 5 }, 'filter AoA -> AoH: the rest of the row is the row being read');
}

# 4. filter() keeping rows, with a frame element that dies on the second read
no_leaks_ok {
	my $aoh = [{ x => 1 }, { x => 2 }, { x => 3 }];
	tie $aoh->[2], 'DiesAfter', { x => 3 }, 1;
	eval { filter($aoh, col('x') > 0) };
} 'filter AoH: a row whose second read dies leaks none of the rows kept before it';
no_leaks_ok {
	my $aoa = [[1], [2], [3]];
	tie $aoa->[2], 'DiesAfter', [3], 1;
	eval { filter($aoa, col(0) > 0) };
} 'filter AoA: a row whose second read dies leaks none of the rows kept before it';

# 2, continued: a tied column whose FETCH empties the frame.  Whether the walk
# meets the other columns before or after the tied one is perl's hash order, so
# there are several, and nothing but the frame refers to them, so that one
# taken before the FETCH and not held is freed by it.  A col() predicate whose
# column has gone croaks, so only what must hold either way is tested: no
# column is freed while it is read, or released twice.
for my $pred ([col('a') > 0, 'a col() predicate'], [sub { 1 }, 'a closure']) {
	SKIP: {
		skip $ref_cell_why, 2 if $ref_cell_aborts;
		my $df = { map { ($_ => [1 .. 4]) } qw(a b c d e f) };
		$df->{x} = [10, 20, 30, 40];
		my $x = $df->{x};
		tie $df->{x}, 'OnceThen', $x, sub { %$df = () };
		eval { filter($df, $pred->[0]); 1 };
		pass("filter HoA, $pred->[1]: a tied column that empties the frame does not crash");
		is_deeply($x, [10, 20, 30, 40], "filter HoA, $pred->[1]: and the tied column is whole");
	}
}

# 5. csort() of a HoA
{
	my $df = { id => [qw(a b c d)], x => [4, 2, 3, 1] };
	tie $df->{x}[2], 'OnceThen', 3, sub { %$df = () };
	my $r;
	lives_ok { $r = csort($df, 'x') } 'csort HoA: a FETCH that empties the frame does not free the columns';
	is_deeply($r, { id => [qw(d b c a)], x => [1, 2, 3, 4] }, 'csort HoA: the frame is sorted as it was');
}

# 6. drop_duplicates()
{
	my $df = { id => [qw(a b a d)], x => [1, 2, 1, 4] };
	tie $df->{x}[1], 'OnceThen', 2, sub { %$df = () };
	lives_ok { drop_duplicates($df) } 'drop_duplicates HoA: a FETCH that empties the frame does not read freed columns';
	for my $aoa (0, 1) {
		my $df = $aoa ? [['a', 1], ['b', 2], ['a', 1]] : [{ id => 'a', x => 1 }, { id => 'b', x => 2 }, { id => 'a', x => 1 }];
		tie +($aoa ? $df->[1][1] : $df->[1]{x}), 'OnceThen', 2, sub { @$df = () };
		lives_ok { drop_duplicates($df) }
			'drop_duplicates ' . ($aoa ? 'AoA' : 'AoH') . ': a FETCH that empties the frame does not read a freed row';
	}
}

# 7. write_table(), which holds a cell while its FETCH runs since 0.3510, so that
# the value is not lost before perl 5.18 either
{
	my $dir = tempdir(CLEANUP => 1);
	# each cell is given a buffer of its own (an append un-shares a copy-on-
	# write string), or freeing the row would leave the text in the literal's
	my $own = sub { $_ .= '' for @_ };
	my $aoa = [[qw(id name x)], ['r1', 'alpha', 1], ['r2', 'beta', 2], ['r3', 'gamma', 3]];
	$own->(@$_) for @$aoa;
	my $row = $aoa->[2];
	tie $row->[2], 'OnceThen', 2, sub { @$row = () };
	lives_ok { write_table($aoa, "$dir/aoa.csv") } 'write_table AoA: a FETCH that empties its row does not write freed text';
	is_deeply(read_table("$dir/aoa.csv", output_type => 'aoa'), [[qw(id name x)], ['r1', 'alpha', 1], ['r2', 'beta', 2], ['r3', 'gamma', 3]],
		'write_table AoA: the row is written as it was read');
	my $aoh = [{ id => 'r1', name => 'alpha', x => 1 }, { id => 'r2', name => 'beta', x => 2 }];
	$own->(values %$_) for @$aoh;
	my $h = $aoh->[1];
	tie $h->{x}, 'OnceThen', 2, sub { %$h = () };
	lives_ok { write_table($aoh, "$dir/aoh.csv", row_names => 0) } 'write_table AoH: a FETCH that empties its row does not write freed text';
	is_deeply(read_table("$dir/aoh.csv", output_type => 'aoa'), [[qw(id name x)], ['r1', 'alpha', 1], ['r2', 'beta', 2]],
		'write_table AoH: the row is written as it was read');
}

# 8. lm(), col2col()
{
	my @y = (3, 5, 6, 9, 11, 12, 15, 17);
	my $df = { x => [1 .. 8], y => [@y] };
	my $x = $df->{x};
	tie $x->[2], 'OnceThen', 3, sub { push @$x, (0) x 5000 };
	my $r;
	lives_ok { $r = lm(formula => 'y ~ x', data => $df) } 'lm: a FETCH that grows its column does not read the freed block';
	my $want = lm(formula => 'y ~ x', data => { x => [1 .. 8], y => [@y] });
	is_deeply($r->{coefficients}, $want->{coefficients}, 'lm: and the fit is the one without the FETCH');
	$df = { x => [1 .. 8], y => [@y] };
	$x = $df->{x};
	tie $x->[2], 'OnceThen', 3, sub { @$x = () };
	# lm() reads every cell of x for its type, and so clears x, before it fits:
	# no row is left, and it says so.  Up to 0.3508 it read one cell for that,
	# and fitted the rows before the FETCH.
	my $ok = eval { lm(formula => 'y ~ x', data => $df); 1 };
	ok(!$ok && $@ =~ /0 degrees of freedom/, 'lm: a FETCH that clears its column does not read a NULL slot')
		or diag("died: $@");
	$df = { x => [1 .. 8], y => [@y] };
	$x = $df->{x};
	tie $x->[2], 'OnceThen', 3, sub { push @$x, (0) x 5000 };
	lives_ok { $r = col2col($df, sub { cor($_[0], $_[1]) }) } 'col2col: a FETCH that grows its column does not read the freed block';
	is($r->{x}{y}, col2col({ x => [1 .. 8], y => [@y] }, sub { cor($_[0], $_[1]) })->{x}{y},
		'col2col: and the answer is the one without the FETCH');
	for my $hoh (0, 1) {
		SKIP: {
			skip $ref_cell_why, 1 if $ref_cell_aborts;
			my $df = $hoh ? { map { ("r$_" => { x => $_, y => $y[$_] }) } 0 .. 5 } : [map { +{ x => $_, y => $y[$_] } } 0 .. 5];
			my $slot = $hoh ? \$df->{r2} : \$df->[2];
			tie $$slot, 'OnceThen', $$slot, sub { $hoh ? (%$df = ()) : (@$df = ()) };
			# when a HoH's walk meets the tied row first, no row is left and the
			# croak "no usable columns found" is right: hash order decides
			eval { col2col($df, sub { cor($_[0], $_[1]) }); 1 };
			pass('col2col ' . ($hoh ? 'HoH' : 'AoH') . ': a tied row that empties the frame frees no row taken before it');
		}
	}
}

# 8, continued: lm(), glm() and predict() reading an AoH or a HoH
{
	my @y = (3, 5, 6, 9, 11, 12, 15, 17);
	my $want = lm(formula => 'y ~ x', data => { x => [1 .. 8], y => [@y] });
	for my $hoh (0, 1) {
		my $what = $hoh ? 'HoH' : 'AoH';
		my $mk = sub {
			my $df = $hoh ? { map { ("r$_" => { x => $_, y => $y[$_ - 1] }) } 1 .. 8 } : [map { +{ x => $_, y => $y[$_ - 1] } } 1 .. 8];
			my $row = $hoh ? $df->{r3} : $df->[2];
			tie $row->{x}, 'OnceThen', 3, sub { $hoh ? (%$df = ()) : (@$df = ()) };
			$df;
		};
		my $r;
		lives_ok { $r = lm(formula => 'y ~ x', data => $mk->()) } "lm $what: a FETCH that empties the frame frees no row";
		# a HoH's rows come in hash order, so the sums are in another order:
		# 1e-15 apart here, against a bound 1e6 times wider for longer NVs
		my $c = $r->{coefficients};
		ok(abs($c->{$_} - $want->{coefficients}{$_}) < 1e-9, "lm $what: and $_ is the one without the FETCH")
			for qw(Intercept x);
		lives_ok { glm(formula => 'y ~ x', data => $mk->()) } "glm $what: a FETCH that empties the frame frees no row";
		my $p;
		lives_ok { $p = predict($want, $mk->()) } "predict $what: a FETCH that empties newdata frees no row";
		is(scalar(ref $p eq 'HASH' ? keys %$p : @$p), 8, "predict $what: and every row is predicted");
	}
}

# 9. summary() of an AoA or a HoA whose tied series empties the frame
for my $aoa (0, 1) {
	SKIP: {
		skip $ref_cell_why, 1 if $ref_cell_aborts;
		my $df = $aoa ? [[1, 2, 3], [4, 5, 6], [7, 8, 9]] : { a => [1, 2, 3], b => [4, 5, 6], c => [7, 8, 9] };
		my $slot = $aoa ? \$df->[1] : \$df->{b};
		tie $$slot, 'OnceThen', $$slot, sub { $aoa ? (@$df = ()) : (%$df = ()) };
		lives_ok { summary($df, return_only => 1, color => 0) }
			'summary ' . ($aoa ? 'AoA' : 'HoA') . ': a tied series that empties the frame is not read as an array';
	}
}

done_testing();
