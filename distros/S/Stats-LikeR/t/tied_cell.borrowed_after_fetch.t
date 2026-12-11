#!/usr/bin/env perl
# A FETCH that frees part of the frame being read, found on 2026-12-09, after
# 0.3504 shipped, by checking a review of LikeR.xs (Kimi, through
# ~/Scripts/mindrouter/chat.py) under valgrind; fixed for the release after
# 0.3504.
#
# 1. transpose() of an AoH or a HoH walked each row hash under iter_keep(),
#    which holds the hash for the walk, but returned before holding a tied
#    one.  A tied row whose FETCH emptied the frame freed the row in mid-walk,
#    and the walk went on through it (valgrind: invalid reads in tp_out_col()).
# 2. transpose() read an entry of a hash after a FETCH that could free it.  Of
#    a HoH it stored every cell of a row under the row's entry in the frame,
#    so a FETCH that emptied the frame stored the rest of the row under a
#    freed entry's key (a plain build stored it under another row's name); of
#    a HoA it named the column from its entry after the column's own FETCH;
#    of an AoH and a HoH it named each output column from the cell's entry in
#    its row after the cell's FETCH, freed if that emptied the row.  Found
#    while fixing case 1.
# 3. table_one() (_t1_col() in LikeR.xs) kept a pointer to each plain cell
#    it read and held only the magical ones, so a later tied cell whose FETCH
#    cleared the earlier rows freed cells it had still to count: perl panics
#    "attempt to copy freed scalar" on an AoH, and the AoA and HoA cases read
#    freed scalars.
#
# The cases are this module's own: R and pandas have no tied cells.  Without
# the fix, on perl 5.44.0, cases 1 and 3 and the HoH row key of case 2 fail on
# a plain build (wrong results, "Out of memory", a panic or a segfault); the
# rest of case 2 reads freed memory that only valgrind reports, or
# AddressSanitizer as t/tied_cell.reshape_mid_copy.t describes.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Config;
use Stats::LikeR qw(transpose table_one);

# Before perl 5.18, mg_get() did not hold the scalar whose magic it ran, so a
# FETCH that frees the cell it was called for loses the value it returns (see
# t/tied_cell.reshape_mid_copy.t).
my $cell_survives = $] >= 5.018;
# A perl before 5.14 built with -DDEBUGGING aborts reading such a cell when the
# value is a reference, in plain perl as in XS (see
# t/tied_cell.reshape_mid_copy.t), so those cases cannot run there.
my $ref_cell_aborts = $] < 5.014 && $Config{ccflags} =~ /-DDEBUGGING\b/;

# A tied hash, the row, whose first FETCH runs $code.
{
	package RowOnceThen;
	sub TIEHASH { my ($class, $code, %h) = @_; return bless { h => \%h, code => $code }, $class }
	sub FETCH {
		my ($self, $k) = @_;
		if (my $code = delete $self->{code}) { $code->() }
		return $self->{h}{$k};
	}
	sub FIRSTKEY { my $h = $_[0]{h}; my $reset = keys %$h; return scalar each %$h }
	sub NEXTKEY  { return scalar each %{ $_[0]{h} } }
	sub EXISTS   { return exists $_[0]{h}{$_[1]} }
	sub STORE    { $_[0]{h}{$_[1]} = $_[2] }
}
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

# A row hash held by nothing but the frame, tied, whose first FETCH runs $code
sub tied_row {
	my ($code, %h) = @_;
	my $row = {};
	tie %$row, 'RowOnceThen', $code, %h;
	return $row;
}

my %wide = (a => 1, b => 2, c => 3, d => 4, e => 5, f => 6);

# 1. transpose() of an AoH or a HoH whose tied row empties the frame
{
	my $aoh;
	$aoh = [{ a => 0, b => 0, c => 0, d => 0 }, tied_row(sub { @$aoh = () }, %wide)];
	my $t;
	lives_ok { $t = transpose($aoh) } 'transpose AoH: a tied row that empties the frame is not walked freed';
	is_deeply($t, {
		(map { $_ => { 0 => 0, 1 => $wide{$_} } } qw(a b c d)),
		(map { $_ => { 1 => $wide{$_} } } qw(e f)),
	}, 'transpose AoH: and every cell of that row is read');
}
{
	my $aoh;
	$aoh = [tied_row(sub { @$aoh = () }, %wide), { a => 0 }];
	throws_ok { transpose($aoh) } qr/AoH mode – row 1 is missing/,
		'transpose AoH: a row the FETCH emptied away is missing, not read';
}
{
	my $hoh;
	$hoh = { r => tied_row(sub { %$hoh = () }, %wide) };
	my $t;
	lives_ok { $t = transpose($hoh) } 'transpose HoH: a tied row that empties the frame is not walked freed';
	is_deeply($t, { map { $_ => { r => $wide{$_} } } keys %wide }, 'transpose HoH: and every cell of that row is read');
}

# 2. transpose(): an entry read after a FETCH that freed it.  Each key that
# matters is built at run time and is in no other hash, so that nothing else
# holds its shared key and the key is freed with the entry: a key written as a
# literal is held by the op tree, and the old code then read a freed entry
# that still named the right key.  Where the tied cell frees itself, its value
# is keyed on $cell_survives.
my ($rowonly, $colonly) = map { join '', $_, 'only', $$ } qw(row col);
{
	my $hoh;
	$hoh = { $rowonly => { a => 1 } };
	tie $hoh->{$rowonly}{a}, 'OnceThen', 7, sub { %$hoh = () };
	my $t;
	lives_ok { $t = transpose($hoh) } 'transpose HoH: a cell that empties the frame does not free its row key';
	is_deeply($t, { a => { $rowonly => 7 } }, 'transpose HoH: and the cell is stored under its own row');
}
SKIP: {
	skip 'a tied column whose FETCH frees it and returns a reference aborts perl before 5.14 under -DDEBUGGING', 2
		if $ref_cell_aborts;
	my $hoa;
	$hoa = { $colonly => undef };
	tie $hoa->{$colonly}, 'OnceThen', [1, 2], sub { %$hoa = () };
	my $t;
	if ($cell_survives) {
		lives_ok { $t = transpose($hoa) } 'transpose HoA: a column that empties the frame does not free its key';
		is_deeply($t, { $colonly => { 0 => 1, 1 => 2 } }, 'transpose HoA: and the column keeps its name');
	} else {
		throws_ok { transpose($hoa) } qr/inner element is not a hash ref/,
			'transpose HoA: a column whose FETCH freed it reads as undef before perl 5.18';
		pass('transpose HoA: (nothing to name)');
	}
}
for my $shape (qw(AoH HoH)) {
	my $row = { $colonly => undef };
	tie $row->{$colonly}, 'OnceThen', 7, sub { %$row = () };
	my $df = $shape eq 'AoH' ? [{ a => 0 }, $row] : { r => $row };
	my $t;
	lives_ok { $t = transpose($df) } "transpose $shape: a cell that empties its row does not free its column key";
	is_deeply($t->{$colonly}, { ($shape eq 'AoH' ? 1 : 'r') => $cell_survives ? 7 : undef },
		"transpose $shape: and the column keeps its name");
}

no_leaks_ok {
	my $aoh;
	$aoh = [{ a => 0 }, tied_row(sub { @$aoh = () }, %wide)];
	transpose($aoh);
} 'transpose AoH: a tied row that empties the frame leaks nothing';
no_leaks_ok {
	my $hoh;
	$hoh = { r => tied_row(sub { %$hoh = () }, %wide) };
	transpose($hoh);
} 'transpose HoH: a tied row that empties the frame leaks nothing';

# 3. table_one() of a frame whose last cell's FETCH frees the cells before it.
# Each answer must be the one for the same frame with no FETCH; the cells are
# strings long enough to be allocated buffers, and the tied cell is in a row the
# FETCH leaves alone, so that its own value survives on perls before 5.18 (see
# t/tied_cell.reshape_mid_copy.t).
my $n = 20;
my @cat = map { "level$_" . ('z' x 40) } 1 .. $n;	# categorical
my @num = map { $_ * 1.5 } 1 .. $n;			# continuous
for my $vals (\@cat, \@num) {
	my $what = $vals == \@cat ? 'categorical' : 'continuous';
	my %frames = (
		AoH => sub {
			my $df = [map { { x => $_ } } @_];
			tie $df->[-1]{x}, 'OnceThen', $_[-1], sub { %{ $df->[$_] } = () for 0 .. $#$df - 1 };
			return $df;
		},
		AoA => sub {
			my $df = [map { [$_] } @_];
			tie $df->[-1][0], 'OnceThen', $_[-1], sub { @{ $df->[$_] } = () for 0 .. $#$df - 1 };
			return $df;
		},
		HoA => sub {
			my $df = { x => [@_] };
			my $col = $df->{x};
			tie $col->[-1], 'OnceThen', $_[-1], sub { splice @$col, 0, $#$col, (undef) x $#$col };
			return $df;
		},
	);
	for my $shape (sort keys %frames) {
		my $var  = $shape eq 'AoA' ? 0 : 'x';
		my $want = table_one($shape eq 'AoA' ? [map { [$_] } @$vals]
		                   : $shape eq 'AoH' ? [map { { x => $_ } } @$vals]
		                   :                   { x => [@$vals] }, vars => [$var]);
		my $got;
		lives_ok { $got = table_one($frames{$shape}->(@$vals), vars => [$var]) }
			"table_one $shape $what: a FETCH that frees the cells before it does not read them freed";
		is_deeply($got, $want, "table_one $shape $what: and every cell is counted as it was read");
	}
	no_leaks_ok { table_one($frames{AoH}->(@$vals), vars => ['x']) }
		"table_one AoH $what: holding the cells leaks none of them";
}

done_testing();
