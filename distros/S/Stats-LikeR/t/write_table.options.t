#!/usr/bin/env perl
# write_table()'s argument handling and the less common paths of the writers,
# each found untested by the mutation analysis of 2026-12-19 (a change to the
# code there failed no test): every option name as the second argument, an
# option set explicitly to its default, row_names given as a string of
# digits, the edges of xlsx_freeze_rows and xlsx_freeze_cols, a col_names with
# a hole in it, a restricted hash with a deleted key, a hash of mixed shapes,
# the worksheet named in a croak from inside a workbook, a LaTeX cell that
# only looks like \includesvg, and a file replaced in place in a directory it
# cannot write.
#
# Hand-written: this is the module's own argument handling, which neither R's
# write.table() nor pandas' to_csv() shares.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Cwd ();
use File::Temp qw(tempdir);
use Hash::Util qw(lock_keys);
use Test::More;
use Stats::LikeR qw(write_table);

my $dir = tempdir(CLEANUP => 1);
my $aoh = [ { a => 1, b => 'x' }, { a => 2, b => 'y' } ];

# The row end a write_table file gets: "\r\n" where perl is a CRLF shop
# (Windows), which is where a '>' open gets :crlf, and "\n" elsewhere.
# Literals below are written with \n and put through nl(), as in
# t/write_table.compressed.pandas.t.
my $NL = do {
	open my $fh, '>', "$dir/nl.probe" or die "cannot write a probe: $!\n";
	my $crlf = grep { $_ eq 'crlf' } PerlIO::get_layers($fh);
	close $fh;
	$crlf ? "\r\n" : "\n";
};
sub nl { (my $s = shift) =~ s/\n/$NL/g; $s }
sub slurp {
	my $f = shift;
	open my $fh, '<:raw', $f or die "cannot read $f: $!";
	local $/;
	return <$fh>;
}

# ---- an option name as the second argument ---------------------------------
# write_table(DATA, NAME => VALUE, ..., file => F): a second argument that is
# an option's name is that option, not the file name.  Each name is tried
# from an empty directory, which must still be empty afterwards.
{
	my %value = (
		data => $aoh, file => undef, col_names => [qw(a b)], row_names => 0,
		sep => ',', delim => ',', undef_val => 'NA', tex => 0, tex_col_align => 'l',
		tex_size => undef, tex_comment => undef, tex_bold_1st_col => 1, tex_format => 0,
		tex_longtable => 0, tex_longtable_head => undef, xlsx => 0, xlsx_sheet => 'S',
		xlsx_comment => undef, xlsx_freeze_rows => 1, xlsx_freeze_cols => 0, quiet => 1,
	);
	my $start = Cwd::getcwd();
	for my $name (sort keys %value) {
		my $empty = "$dir/opt_$name";
		mkdir $empty or die "cannot make $empty: $!";
		chdir $empty or die "cannot chdir to $empty: $!";
		my $f = "$dir/opt_$name.csv";
		my @args = $name eq 'file' ? (file => $f) : ($name => $value{$name}, file => $f);
		my $ok = eval { write_table($aoh, @args, quiet => 1); 1 };
		my $err = $@;
		opendir my $dh, '.' or die "cannot read $empty: $!";
		my @left = grep { !/\A\.\.?\z/ } readdir $dh;
		closedir $dh;
		chdir $start or die "cannot chdir back to $start: $!";
		ok($ok, "'$name' as the second argument is an option") or diag $err;
		is_deeply(\@left, [], "'$name' as the second argument names no file");
		is(slurp($f), nl("a,b\n1,x\n2,y\n"), "'$name' as the second argument: the table went to 'file'");
	}
}

# ---- an option given its default -------------------------------------------
{
	my $base = "$dir/default.tex";
	write_table($aoh, $base, quiet => 1);
	for my $opt ([ tex_format => 0 ], [ tex_longtable => 0 ], [ tex_bold_1st_col => 1 ], [ tex => 1 ], [ xlsx => 0 ]) {
		my $f = "$dir/explicit_$opt->[0].tex";
		write_table($aoh, $f, quiet => 1, @$opt);
		is(slurp($f), slurp($base), "$opt->[0] => $opt->[1] writes what leaving it out writes");
	}
	my $f = "$dir/not_bold.tex";
	write_table($aoh, $f, quiet => 1, tex_bold_1st_col => 0);
	unlike(slurp($f), qr/\\textbf\{1\}/, 'tex_bold_1st_col => 0 leaves the first column plain');
	$f = "$dir/text.tex";
	write_table($aoh, $f, quiet => 1, tex => 0);
	is(slurp($f), nl("a,b\n1,x\n2,y\n"), 'tex => 0 writes delimited text to a .tex name');
	$f = "$dir/text.xlsx";
	write_table($aoh, $f, quiet => 1, xlsx => 0);
	is(slurp($f), nl("a,b\n1,x\n2,y\n"), 'xlsx => 0 writes delimited text to an .xlsx name');
}

# ---- row_names as a string of digits ----------------------------------------
# A string of digits is a flag, not a column name: true unless it is 0.  The
# check for a non-digit compares each byte with '0' and '9', so both are here.
{
	my $f = "$dir/rn.csv";
	for my $rn (qw(1 2 9 10 09 90)) {
		write_table($aoh, $f, quiet => 1, row_names => $rn);
		is(slurp($f), nl(",a,b\n1,1,x\n2,2,y\n"), "row_names => '$rn' numbers the rows");
	}
	write_table($aoh, $f, quiet => 1, row_names => '0');
	is(slurp($f), nl("a,b\n1,x\n2,y\n"), "row_names => '0' writes no row names");
	write_table([ { a => 1, '9a' => 'p' }, { a => 2, '9a' => 'q' } ], $f, quiet => 1, row_names => '9a');
	is(slurp($f), nl("9a,a\np,1\nq,2\n"), "row_names => '9a' names a column");
}

# ---- xlsx_freeze_rows and xlsx_freeze_cols at their edges ----------------------
{
	my $f = "$dir/freeze.xlsx";
	for my $v (0, 1048575) {
		ok(eval { write_table($aoh, $f, quiet => 1, xlsx_freeze_rows => $v); 1 }, "xlsx_freeze_rows => $v is allowed");
	}
	for my $v (0, 16383) {
		ok(eval { write_table($aoh, $f, quiet => 1, xlsx_freeze_cols => $v); 1 }, "xlsx_freeze_cols => $v is allowed");
	}
	for my $v (-1, 1048576) {
		eval { write_table($aoh, $f, quiet => 1, xlsx_freeze_rows => $v) };
		like($@, qr/'xlsx_freeze_rows' must be a non-negative integer no larger than 1048575/, "xlsx_freeze_rows => $v is refused");
	}
	for my $v (-1, 16384) {
		eval { write_table($aoh, $f, quiet => 1, xlsx_freeze_cols => $v) };
		like($@, qr/'xlsx_freeze_cols' must be a non-negative integer no larger than 16383/, "xlsx_freeze_cols => $v is refused");
	}
}

# ---- col_names with a hole ---------------------------------------------------
# The hole is not filled in: write_table() only reads the caller's array.
{
	my $f = "$dir/hole.csv";
	my @cn;
	$cn[1] = 'a';
	write_table({ a => [ 1, 2 ], b => [ 3, 4 ] }, $f, quiet => 1, col_names => \@cn);
	is(slurp($f), nl("a\n1\n2\n"), 'HoA: a hole in col_names names no column');
	ok(!exists $cn[0], 'HoA: the hole is still a hole');
	my @w;
	{
		local $SIG{__WARN__} = sub { push @w, $_[0] };
		write_table([ [ 1, 2 ] ], $f, quiet => 1, col_names => \@cn);
	}
	is(slurp($f), nl(",a\n1,2\n"), 'AoA: a hole in col_names is an empty header cell');
	like($w[0] // '', qr/1 column of '.*' has no name in the header \(the first is column 1\)/, 'AoA: and is warned about');
	ok(!exists $cn[0], 'AoA: the hole is still a hole');
}

# ---- a restricted hash with a deleted key -----------------------------------
# lock_keys() keeps a deleted key as a placeholder, which is no column.
{
	my %r = (a => 1, b => 2, c => 3);
	lock_keys(%r);
	delete $r{c};
	my $f = "$dir/locked.csv";
	write_table([ \%r, { a => 4, b => 5 } ], $f, quiet => 1);
	is(slurp($f), nl("a,b\n1,2\n4,5\n"), "AoH: a locked row's deleted key is no column");
}

# ---- a hash whose values are not all of one shape --------------------------
# The first value sets the shape: a reference to anything but a hash or an
# array is refused outright, and a later value of another shape is "mixed".
# Which value comes first is the hash's order, so a mixed hash may be named
# by any of the three shapes.
{
	my $f = "$dir/shape.csv";
	my $mixed = 'Mixed data types detected\. Ensure all values are (?:ARRAY references|HASH references|scalars for a flat hash)\.';
	my @case = (
		[ 'a scalar ref',             { a => \1 },                       'Data values must be either all HASHes, all ARRAYs, or all scalars' ],
		[ 'a code ref',               { a => sub { 1 } },                'Data values must be either all HASHes, all ARRAYs, or all scalars' ],
		[ 'an array and a hash',      { a => [1], b => { x => 1 } },     $mixed ],
		[ 'two hashes and an array',  { a => { x => 1 }, b => { y => 2 }, c => [1] }, $mixed ],
		[ 'scalars and an array',     { a => 1, b => [1], c => 2 },      $mixed ],
	);
	for my $c (@case) {
		my ($what, $data, $msg) = @$c;
		eval { write_table($data, $f, quiet => 1) };
		like($@, qr/\Awrite_table: $msg\n\z/, "a hash of $what is refused");
	}
}

# ---- a croak from inside a workbook names the worksheet ------------------------
{
	my %shape = (
		AoH => [ { a => [1] } ],
		AoA => [ ['a'], [ [1] ] ],
		HoA => { a => [ [1] ] },
		HoH => { r => { a => [1] } },
	);
	for my $s (sort keys %shape) {
		eval { write_table({ S => $shape{$s}, T => [ { a => 1 } ] }, "$dir/book_$s.xlsx", quiet => 1) };
		is($@, "write_table: sheet 'S': Cannot write nested reference types to table\n",
			"$s sheet: the nested-reference croak names the sheet");
	}
}

# ---- a LaTeX cell that only looks like \includesvg ---------------------------
# Only a cell from \includesvg to ".svg}" passes through as LaTeX; one that
# merely ends ".svg}" or starts \includesvg is escaped like any other.
{
	my $f = "$dir/svg.tex";
	write_table([ ['g'], ['look{a_b.svg}'], ['\includesvg{a_b}'], ['\includesvg[w]{p_q.svg}'], ['.svg}'] ], $f,
		quiet => 1, tex_bold_1st_col => 0);
	my $t = slurp($f);
	ok(index($t, nl("look{a\\_b.svg}\\\\\n")) >= 0, 'a cell ending .svg} is escaped');
	ok(index($t, nl("\\includesvg{a\\_b}\\\\\n")) >= 0, 'a cell starting \includesvg without .svg} is escaped');
	ok(index($t, nl("\\includesvg[w]{p_q.svg}\\\\\n")) >= 0, 'an \includesvg cell passes through');
	ok(index($t, nl(".svg}\\\\\n")) >= 0, 'a cell of .svg} alone is written');
}

# ---- a writable file in a directory that cannot be written -----------------------
# The file is normally replaced by renaming a temporary beside it; where no
# temporary can be made it is written in place, and no temporary name is left
# for the rename to find.
SKIP: {
	skip 'directory permissions are not POSIX here', 3 if $^O eq 'MSWin32' || $^O eq 'cygwin';
	skip 'root can write any directory', 3 if $> == 0;
	my $ro = "$dir/ro";
	mkdir $ro or die "cannot make $ro: $!";
	my $f = "$ro/t.csv";
	open my $fh, '>', $f or die "cannot write $f: $!";
	print {$fh} "old\n";
	close $fh;
	chmod 0555, $ro or die "cannot chmod $ro: $!";
	if (open my $probe, '>', "$ro/probe") {
		close $probe;
		unlink "$ro/probe";
		chmod 0755, $ro;
		skip 'this directory can still be written', 3;
	}
	my $ok = eval { write_table($aoh, $f, quiet => 1); 1 };
	my $err = $@;
	opendir my $dh, $ro or die "cannot read $ro: $!";
	my @left = sort grep { !/\A\.\.?\z/ } readdir $dh;
	closedir $dh;
	chmod 0755, $ro;
	ok($ok, 'a writable file in a read-only directory is written') or diag $err;
	is(slurp($f), nl("a,b\n1,x\n2,y\n"), 'in place, with the whole table');
	is_deeply(\@left, ['t.csv'], 'and nothing else is left in the directory');
}

done_testing();
