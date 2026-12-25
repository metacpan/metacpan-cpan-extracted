#!/usr/bin/env perl
# write_table() reads the format, the compression and the default sep from the
# file name's extension in any case, as read_table() does.
#
# Up to 0.3507 write_table() knew only the all-lowercase and all-uppercase
# spellings (".tsv" and ".TSV"), while read_table() matches with /i.  A file
# named Data.Tsv was written comma-separated and read back as one column named
# "a,b", Book.Xlsx was written as CSV text that read_table() then refused as
# "not a readable .xlsx workbook", and x.csv.Gz was written uncompressed.
#
# Provenance:
#   * pandas 3.0.4, pandas/io/common.py, infer_compression(): the compression
#     of to_csv(compression='infer') is found by
#     "filepath_or_buffer.lower().endswith(extension)", so the case of ".gz"
#     and ".bz2" does not matter.  pandas' own test,
#     tests/io/test_common.py::test_infer_compression_from_path, crosses
#     ".gz"/".GZ" and ".bz2"/".BZ2" (tests/io/conftest.py,
#     _compression_formats_params); the mixed-case names here follow the
#     lower() it tests.  to_csv('p.csv.Gz') and to_csv('p.csv.bZ2') under
#     pandas 3.0.4 wrote the gzip magic 1f 8b and "BZh" (checked 2026-12-19).
#   * Stats::LikeR's own read_table() (lib/Stats/LikeR.pm): .tsv picks a tab
#     with /\.tsv\z/i, .xlsx is /\.xl(?:sx|sm|tx|tm)\z/i, and the compressed
#     suffix is stripped with /\.(?:gz|bgz|bz2)\z/i, so each file below must
#     read back as the table written.
#   pandas departs on one point: ExcelWriter refuses "p.Xlsx" ("No engine for
#   filetype: 'Xlsx'"), where write_table() writes the workbook the name asks
#   for, as read_table() would read it.

require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp qw(tempdir);
use Test::More;
use Stats::LikeR qw(write_table read_table);

my $dir = tempdir(CLEANUP => 1);

# The row end a write_table file gets: "\r\n" where perl is a CRLF shop
# (Windows), which is where a '>' open gets :crlf, and "\n" elsewhere; a
# compressed file holds the same text.  Literals below are written with \n and
# put through nl(), as in t/write_table.compressed.pandas.t.
my $NL = do {
	open my $fh, '>', "$dir/nl.probe" or die "cannot write a probe: $!\n";
	my $crlf = grep { $_ eq 'crlf' } PerlIO::get_layers($fh);
	close $fh;
	$crlf ? "\r\n" : "\n";
};
sub nl { (my $s = shift) =~ s/\n/$NL/g; $s }
my $aoa = [ [qw(a b)], [ 1, 'x' ], [ 2, 'y' ] ];

sub head_bytes {
	my ($file, $n) = @_;
	open my $fh, '<:raw', $file or die "cannot read $file: $!";
	my $buf;
	read $fh, $buf, $n;
	return $buf;
}

# [name, the first bytes the file must start with, what it is]
my @case = (
	[ 'Data.Tsv',      nl("a\tb\n"),   'tab-separated text' ],
	[ 'data.tSV',      nl("a\tb\n"),   'tab-separated text' ],
	[ 'Data.Csv',      nl("a,b\n"),    'comma-separated text' ],
	[ 'Book.Xlsx',     "PK\x03\x04",   'an .xlsx (zip) archive' ],
	[ 'book.xLSX',     "PK\x03\x04",   'an .xlsx (zip) archive' ],
	[ 'Table.Tex',     '%written by ', 'a LaTeX table' ],
	[ 'x.csv.Gz',      "\x1f\x8b",     'gzip' ],
	[ 'x.csv.gZ',      "\x1f\x8b",     'gzip' ],
	[ 'x.Tsv.Gz',      "\x1f\x8b",     'gzip' ],
	[ 'y.csv.Bz2',     'BZh',          'bzip2' ],
	[ 'y.TSV.bZ2',     'BZh',          'bzip2' ],
);

for my $c (@case) {
	my ($name, $magic, $what) = @$c;
	my $f = "$dir/$name";
	write_table($aoa, $f, quiet => 1);
	is(head_bytes($f, length $magic), $magic, "$name is written as $what");
	next if $name =~ /\.tex\z/i;    # read_table() does not read LaTeX
	my $back = read_table($f, output_type => 'aoa');
	is_deeply($back, [ [qw(a b)], [ 1, 'x' ], [ 2, 'y' ] ], "$name reads back as the table written");
}

# The compressed text inside keeps the sep its own extension gives it.
{
	my $f = "$dir/tab.Tsv.Gz";
	write_table($aoa, $f, quiet => 1);
	require IO::Uncompress::Gunzip;
	my $text;
	IO::Uncompress::Gunzip::gunzip($f => \$text) or die "gunzip $f failed";
	is($text, nl("a\tb\n1\tx\n2\ty\n"), 'tab.Tsv.Gz holds tab-separated text');
}

# An explicit option still wins over the name, in any case.
{
	my $f = "$dir/forced.Tex";
	write_table($aoa, $f, quiet => 1, tex => 0);
	is(head_bytes($f, length nl("a,b\n")), nl("a,b\n"), 'tex => 0 writes text to a .Tex name');
	$f = "$dir/forced.Xlsx";
	write_table($aoa, $f, quiet => 1, xlsx => 0);
	is(head_bytes($f, length nl("a,b\n")), nl("a,b\n"), 'xlsx => 0 writes text to a .Xlsx name');
	$f = "$dir/forced.Tsv";
	write_table($aoa, $f, quiet => 1, sep => ';');
	is(head_bytes($f, length nl("a;b\n")), nl("a;b\n"), 'an explicit sep wins over a .Tsv name');
}

# The refusals read the name the same way.
{
	for my $name (qw(v.Bgz v.bGZ v.vcf.Bgz)) {
		eval { write_table($aoa, "$dir/$name", quiet => 1) };
		like($@, qr/names a bgzip \(BGZF\) file/, "$name is refused as bgzip");
	}
	for my $name (qw(w.Xlsx.Gz w.Tex.bz2)) {
		eval { write_table($aoa, "$dir/$name", quiet => 1) };
		like($@, qr/names a compressed file, and only delimited text is written compressed/,
			"$name is refused: only delimited text is compressed");
	}
}

# A name no longer than an extension, or the extension alone, is handled.
{
	for my $name (qw(.gz .GZ .tsv .Xlsx gz tsv)) {
		my $f = "$dir/$name";
		my $ok = eval { write_table($aoa, $f, quiet => 1); 1 };
		ok($ok, "a file named '$name' is written") or diag $@;
	}
	is(head_bytes("$dir/.tsv", length nl("a\tb\n")), nl("a\tb\n"), "'.tsv' alone is tab-separated");
	is(head_bytes("$dir/.GZ", 2), "\x1f\x8b", "'.GZ' alone is gzip");
	is(head_bytes("$dir/tsv", length nl("a,b\n")), nl("a,b\n"), "'tsv' with no dot is comma-separated");
}

done_testing();
