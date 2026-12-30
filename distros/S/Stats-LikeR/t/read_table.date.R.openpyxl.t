#!/usr/bin/env perl
#
# read_table's colClasses => 'date': an .xlsx's serial numbers, a text file's
# dates and an .ods's, stored as ISO text.
#
# An .xlsx holds a date as a number of days and marks it as a date only by the
# cell's format, which read_table does not read, so colClasses => 'character'
# gave '46341' for a cell showing 11/15/26.
#
# Provenance:
#   openpyxl 3.1.5, openpyxl.utils.datetime.from_excel(), which is what
#     pandas.read_excel() reads an .xlsx's dates through: every line of @serial,
#     printed by t/read_table.date.openpyxl.py.  Outside that table, every whole
#     serial of both systems and 199,998 random ones with a time of day were
#     compared with it on 2026-12-28, and none differed.
#   R 4.6.1, tests/reg-tests-2.R, "extensions to read.table":
#     read.table(foo, colClasses = c(NA, NA, "NULL", "character", "Date",
#     "POSIXct")), with its result in tests/reg-tests-2.Rout.save.
#   R 4.6.2, as.Date(), which read.table() calls for the class "Date": every line
#     of @text was run through it.
#
# Where this departs from them on purpose:
#   - serial 60 is 1900-02-29 to Excel, a day there never was; from_excel() makes
#     it the 28th, which is serial 59's, and here it is an error.
#   - as.Date() drops whatever follows the date, a time of day included, and
#     reads '11/12/2026' as 0011-12-20.  Here a time is kept and the rest is an
#     error.

require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp 'tempdir';
use Test::More;
use Stats::LikeR 'read_table';

my $HAVE_ZIP = eval { require IO::Compress::Zip; 1 };	# core, but some vendors split it out
my $dir = tempdir(CLEANUP => 1);
my $n = 0;

sub textfile {
	my ($text, $ext) = @_;
	my $path = "$dir/d" . $n++ . ($ext // '.csv');
	open my $fh, '>:raw', $path or die "cannot write $path: $!";
	print {$fh} $text;
	close $fh or die "cannot write $path: $!";
	return $path;
}
sub zipped {
	my ($ext, @member) = @_;	# name, content, name, content, ...
	my $path = "$dir/d" . $n++ . $ext;
	my $z = IO::Compress::Zip->new($path, Name => shift @member) or die "cannot write $path";
	$z->print(shift @member);
	while (my ($name, $content) = splice @member, 0, 2) {
		$z->newStream(Name => $name) or die "cannot add $name to $path";
		$z->print($content);
	}
	$z->close;
	return $path;
}
# An .xlsx of the given worksheets, each an ARRAY of rows of cells: undef = no
# cell, a reference to a string = a text cell, anything else = a number.
# $pr is written into <workbookPr>.
sub xlsx {
	my ($pr, @sheet) = @_;
	my $ns  = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
	my $doc = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
	my (@member, $list, $rels);
	for my $i (1 .. @sheet) {
		my $xml = '';
		my $r = 0;
		for my $row (@{ $sheet[$i - 1] }) {
			$r++;
			$xml .= qq{<row r="$r">};
			for my $c (0 .. $#$row) {
				my $v = $row->[$c];
				next unless defined $v;
				my $at = 'r="' . chr(65 + $c) . $r . '"';
				$xml .= ref $v ? qq{<c $at t="inlineStr"><is><t>$$v</t></is></c>} : qq{<c $at s="1"><v>$v</v></c>};
			}
			$xml .= '</row>';
		}
		push @member, "xl/worksheets/sheet$i.xml", qq{<worksheet xmlns="$ns"><sheetData>$xml</sheetData></worksheet>};
		$list .= qq{<sheet name="S$i" sheetId="$i" r:id="rId$i"/>};
		$rels .= qq{<Relationship Id="rId$i" Type="$doc/worksheet" Target="worksheets/sheet$i.xml"/>};
	}
	return zipped('.xlsx',
		'xl/workbook.xml', qq{<workbook xmlns="$ns" xmlns:r="$doc"><workbookPr$pr/><sheets>$list</sheets></workbook>},
		'xl/_rels/workbook.xml.rels', qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$rels</Relationships>},
		@member);
}
# The column d of $file, read as a date by the parser and, with the private
# '_closure', by read_table's own row closure; the two must agree.
sub dates {
	my ($file, $name, @opt) = @_;
	my @got = map { read_table($file, 'output_type' => 'hoa', 'colClasses' => { 'd' => 'date' }, @opt, @$_)->{d} } [], ['_closure' => 1];
	is_deeply $got[1], $got[0], "$name: the closure agrees";
	return $got[0];
}
# The error reading $file gives, the same both ways.
sub refusal {
	my ($file, $name, @opt) = @_;
	my @err = map { eval { read_table($file, 'colClasses' => { 'd' => 'date' }, @opt, @$_) }; $@ } [], ['_closure' => 1];
	is $err[1], $err[0], "$name: the closure refuses it in the same words";
	return $err[0];
}

# ---- an .xlsx's serial numbers ------------------------------------------
my @serial = (	# serial, from 1900, from 1904; undef = no date
	['1', '1900-01-01', '1904-01-02'],
	['2', '1900-01-02', '1904-01-03'],
	['31', '1900-01-31', '1904-02-01'],
	['32', '1900-02-01', '1904-02-02'],
	['58', '1900-02-27', '1904-02-28'],
	['59', '1900-02-28', '1904-02-29'],
	['59.5', '1900-02-28T12:00:00', '1904-02-29T12:00:00'],
	['61', '1900-03-01', '1904-03-02'],
	['366', '1900-12-31', '1905-01-01'],
	['367', '1901-01-01', '1905-01-02'],
	['1462', '1904-01-01', '1908-01-02'],
	['25569', '1970-01-01', '1974-01-02'],
	['36585', '2000-02-29', '2004-03-01'],
	['36586', '2000-03-01', '2004-03-02'],
	['45351', '2024-02-29', '2028-03-01'],
	['46341', '2026-11-15', '2030-11-16'],
	['46341.0', '2026-11-15', '2030-11-16'],
	['4.6341E4', '2026-11-15', '2030-11-16'],
	['46341.5625', '2026-11-15T13:30:00', '2030-11-16T13:30:00'],
	['46341.114583333336', '2026-11-15T02:45:00', '2030-11-16T02:45:00'],
	['42370.114931712966', '2016-01-01T02:45:30.1', '2020-01-02T02:45:30.1'],
	['46341.999999999', '2026-11-16', '2030-11-17'],
	['46341.99999', '2026-11-15T23:59:59.136', '2030-11-16T23:59:59.136'],
	['73109', '2100-02-28', '2104-03-01'],
	['73110', '2100-03-01', '2104-03-02'],
	['2957003', '9995-12-30', '9999-12-31'],
	['2958465', '9999-12-31', undef],
	['2958465.75', '9999-12-31T18:00:00', undef],
);
SKIP: {
	skip 'IO::Compress::Zip (core) is not installed', 1 unless $HAVE_ZIP;
	for my $sys ([1, '', '1900'], [2, ' date1904="1"', '1904']) {
		my ($col, $pr, $name) = @$sys;
		my @case = grep { defined $_->[$col] } @serial;
		my $got = dates(xlsx($pr, [[\'d'], map { [$_->[0]] } @case]), "from $name");
		is $got->[$_], $case[$_][$col], "from $name: serial $case[$_][0]" for 0 .. $#case;
	}
	is_deeply dates(xlsx($_->[0], [[\'d'], [1462]]), "workbookPr$_->[0]"), [$_->[1]], "workbookPr$_->[0]"
		for [' date1904="true"', '1908-01-02'], [' date1904="0"', '1904-01-01'],
		    [' date1904="false"', '1904-01-01'], [" backupFile='1' date1904='1'", '1908-01-02'];
	is_deeply dates(xlsx(' date1904="1"', [[\'d'], [0], ['0.5']]), 'serial 0'), ['1904-01-01', '1904-01-01T12:00:00'],
		'from 1904: serial 0 is the first day';

	for my $bad ('0', '0.5', '60', '60.5', '59.9999999999', '-1', '2958466', '2958465.9999999999', '1e300', 'NaN', 'Inf') {
		my $f = xlsx('', [[\'d'], [46341], [$bad]]);
		is refusal($f, "serial $bad"),
			"read_table: colClasses makes column 'd' (field 1) a date, but data row 2 of $f has '$bad' there\n",
			"from 1900: serial $bad is no date";
	}
	like refusal(xlsx(' date1904="1"', [[\'d'], [$_]]), "1904 serial $_"), qr/ a date, but data row 1 /, "from 1904: serial $_ is no date"
		for '-1', '2957004';

	# text cells beside numbers, and cells with nothing in them
	is_deeply dates(xlsx('', [[\'d', \'x'], [46341, 1], [undef, 2], [\'2026/1/5', 3], [\'n/a', 4]]), 'mixed', 'na_strings' => 'n/a'),
		['2026-11-15', undef, '2026-01-05', undef], 'a date typed as text, an empty cell and an na_strings cell';
	like refusal(xlsx('', [[\'d'], [\'11/15/2026']]), 'text'), qr{has '11/15/2026' there}, 'a text cell that is no ISO date is refused';

	# every shape, and the sheets of a workbook read whole
	my $f = xlsx('', [[\'id', \'d'], [\'a', 46341], [\'b', 46372]]);
	my %want = (
		'aoh' => [{ 'id' => 'a', 'd' => '2026-11-15' }, { 'id' => 'b', 'd' => '2026-12-16' }],
		'hoa' => { 'id' => ['a', 'b'], 'd' => ['2026-11-15', '2026-12-16'] },
		'hoh' => { 'a' => { 'd' => '2026-11-15' }, 'b' => { 'd' => '2026-12-16' } },
		'aoa' => [['id', 'd'], ['a', '2026-11-15'], ['b', '2026-12-16']],
	);
	for my $shape (sort keys %want) {
		is_deeply read_table($f, 'output_type' => $shape, 'colClasses' => { 'd' => 'date' }, @$_), $want{$shape}, "$shape @$_"
			for [], ['_closure' => 1];
	}
	is_deeply read_table($f, 'output_type' => 'hoh', 'row_names' => 'd', 'colClasses' => [undef, 'Date']),
		{ '2026-11-15' => { 'id' => 'a' }, '2026-12-16' => { 'id' => 'b' } }, 'a date as the row name, by position, in R\'s spelling';
	is_deeply read_table(xlsx(' date1904="1"', [[\'d'], [1]], [[\'d'], [2]]), 'colClasses' => 'date'),
		{ 'S1' => [{ 'd' => '1904-01-02' }], 'S2' => [{ 'd' => '1904-01-03' }] }, 'every sheet of a 1904 workbook';

	# a filter runs first, on the number; what it writes back is converted
	my @seen;
	is_deeply read_table($f, 'colClasses' => { 'd' => 'date' }, 'filter' => { 'd' => sub { push @seen, "$_"; $_ > 46350 } }),
		[{ 'id' => 'b', 'd' => '2026-12-16' }], 'a filter keeps rows by the serial number';
	is_deeply \@seen, [46341, 46372], '... which is what it is shown';
	is_deeply dates($f, 'filter', 'filter' => { 'd' => sub { $_ += 0.25; 1 } }), ['2026-11-15T06:00:00', '2026-12-16T06:00:00'],
		'a number a filter writes back is a serial number';

	# the default, and 'character', are as they were
	is_deeply read_table($f, 'output_type' => 'hoa')->{d}, [46341, 46372], 'with no class the number is returned';
	is_deeply read_table($f, 'output_type' => 'hoa', 'colClasses' => 'character')->{d}, ['46341', '46372'], "'character' is the number's text";
}

# ---- an .ods's dates ----------------------------------------------------
SKIP: {
	skip 'IO::Compress::Zip (core) is not installed', 1 unless $HAVE_ZIP;
	my $cell = sub { qq{<table:table-row><table:table-cell $_[0]><text:p>$_[1]</text:p></table:table-cell></table:table-row>} };
	my $ods = sub {
		return zipped('.ods', 'mimetype', 'application/vnd.oasis.opendocument.spreadsheet', 'content.xml',
			'<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"'
			. ' xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
			. '<office:body><office:spreadsheet><table:table table:name="S">' . $cell->('office:value-type="string"', 'd') . join('', @_)
			. '</table:table></office:spreadsheet></office:body></office:document-content>');
	};
	my $date = sub { $cell->(qq{office:value-type="date" office:date-value="$_[0]"}, 'as shown') };
	is_deeply dates($ods->(map { $date->($_) } '2015-01-01', '2015-01-01T00:00:00', '2015-01-01T02:45:56.100000000'), '.ods'),
		['2015-01-01', '2015-01-01', '2015-01-01T02:45:56.1'], '.ods: midnight is no time of day, and a fraction loses its zeros';
	like refusal($ods->($cell->('office:value-type="float" office:value="46341"', '46341')), '.ods number'),
		qr/ a date, but data row 1 .* has '46341' there/, '.ods: a number is no date, since the format has a type for dates';
}

# ---- text files ---------------------------------------------------------
{
	# R's reg-tests-2.R; its V6 is a POSIXct, printed 2004-01-01 12:00:00
	my $f = textfile(join '', map { "$_\n" }
		'"1" "a" "1" "A" "2004-01-01" "2004-01-01 12:00"',
		'"2" "b" "2" "B" "2004-02-01" "2004-02-01 12:00"',
		'"3" "c" "3" "C" "2004-03-01" "2004-03-01 12:00"');
	is_deeply read_table($f, 'sep' => ' ', 'header' => 0, 'output_type' => 'aoa', 'colClasses' => [undef, undef, undef, 'character', 'Date', 'date']),
		[[map { "V$_" } 1 .. 6],
		 [1, 'a', 1, 'A', '2004-01-01', '2004-01-01T12:00:00'],
		 [2, 'b', 2, 'B', '2004-02-01', '2004-02-01T12:00:00'],
		 [3, 'c', 3, 'C', '2004-03-01', '2004-03-01T12:00:00']], 'R: read.table(colClasses = c(..., "Date", "POSIXct"))';
}
my @text = (	# text, read_table, as.Date() when that differs ('' = an error there)
	['2026-11-15', '2026-11-15'], ['2026/11/15', '2026-11-15'], ['2026-1-5', '2026-01-05'], ['2026/1/5', '2026-01-05'],
	[' 2026-11-15 ', '2026-11-15'], ['2024-02-29', '2024-02-29'], ['2000-02-29', '2000-02-29'],
	['2026-11-15 13:30', '2026-11-15T13:30:00', '2026-11-15'], ['2008-04-22 09:45', '2008-04-22T09:45:00', '2008-04-22'],
	['2026-11-15xyz', undef, '2026-11-15'], ['11/12/2026', undef, '0011-12-20'],
	map { [$_, undef, ''] } '11/15/2026', '20261115', '46341', '2026-02-29', '1900-02-29', '2026-13-01', '2026-11-31', '2026-11/15', '15 Nov 2026',
);
# read_table's own: the time of day, which as.Date() does not read
push @text, map { [$_->[0], $_->[1]] }
	['2026-11-15T13:30', '2026-11-15T13:30:00'], ['2026-11-15T9:05:07', '2026-11-15T09:05:07'], ['2026-11-15 00:00:00', '2026-11-15'],
	['2026-11-15T00:00:00.000', '2026-11-15'], ['2026-11-15T00:00:00.5', '2026-11-15T00:00:00.5'],
	['2026-11-15T23:59:59.123456789', '2026-11-15T23:59:59.123456789'], ['9999-12-31T23:59:59.999999999', '9999-12-31T23:59:59.999999999'],
	map { [$_, undef] } '2026-11-15T', '2026-11-15 13', '2026-11-15T13:5', '2026-11-15T24:00', '2026-11-15T13:60', '2026-11-15T13:30:60',
		'2026-11-15T13:30:', '2026-11-15T13:30:00.', '2026-11-15T13:30:00.1234567890', '2026-11-15T13:30:00Z', '2026-11-15T13:30+02:00',
		'2026-11-15  13:30', '2026-00-10', '2026-10-00', '2026-10-', '2026-10', '26-10-10', '12026-10-10', '-026-10-10', '2026-100-1', 'x';
for my $c (@text) {
	my ($in, $want) = @$c;
	my $f = textfile("id,d\n1,$in\n");
	if (defined $want) { is_deeply dates($f, "text '$in'"), [$want], "text: '$in'" }
	else {
		is refusal($f, "text '$in'"), "read_table: colClasses makes column 'd' (field 2) a date, but data row 1 of $f has '$in' there\n",
			"text: '$in' is refused";
	}
}
{
	# enough rows that a repeated date's cells share one string (S_cell_shared())
	my $f = textfile("d,x\n" . join '', map { sprintf "2026/%d/%d,%d\n", 1 + $_ % 3, 1 + $_ % 7, $_ } 0 .. 999);
	is_deeply dates($f, 'repeated dates'), [map { sprintf '2026-%02d-%02d', 1 + $_ % 3, 1 + $_ % 7 } 0 .. 999], 'a column of repeated dates';
	my $g = textfile("d,x\n2026/1/5,1\nzz,2,3\n");
	like refusal($g, 'ragged'), qr/^Alignment error on .* data row 2 /, 'a ragged row is an alignment error before a bad date';
	is_deeply read_table(textfile("d,x\nzz,1\n"), 'drop_cols' => 'd', 'colClasses' => { 'd' => 'date' }), [{ 'x' => 1 }],
		'a column left out is not looked at';
	like refusal(textfile("d\n2026-1-5\n"), 'filter number', 'filter' => { 'd' => sub { $_ = 46341; 1 } }), qr/has '46341' there/,
		'text: a number a filter writes back is no date';
}

# ---- leaks --------------------------------------------------------------
SKIP: {
	skip 'Test::LeakTrace is not installed', 4 unless eval { require Test::LeakTrace; 1 };
	skip 'under Devel::Cover', 4 if $INC{'Devel/Cover.pm'};
	my @file = (textfile("d,x\n2026-1-5,1\n"), textfile("d,x\n2026-1-5,1\nzz,2\n"));
	push @file, xlsx('', [[\'d', \'x'], [46341, 1], [\'2026/1/5', 2]]), xlsx('', [[\'d', \'x'], [46341, 1], [\'zz', 2]]) if $HAVE_ZIP;
	for my $f (@file) {
		my $read = sub { eval { read_table($f, 'colClasses' => { 'd' => 'date' }) } };
		$read->();	# loads what a first read loads
		Test::LeakTrace::no_leaks_ok($read, 'no leaks: ' . ($f =~ /xlsx/ ? 'an .xlsx' : 'a .csv'));
	}
}

done_testing();
