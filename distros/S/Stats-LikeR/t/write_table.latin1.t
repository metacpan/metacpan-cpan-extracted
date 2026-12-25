#!/usr/bin/env perl
# write_table() of cells whose bytes are not UTF-8: every format reads them as
# Latin-1 and writes the UTF-8 of those characters, cell after cell.
#
# Since 0.3426 (the maintainer's request that letters such as é "come out
# looking the same") a field is written as it stands when its bytes are valid
# UTF-8 and read as Latin-1 and encoded when not.  The mutation analysis of
# 2026-12-19 found three ways that could break with no test failing:
#   * the delimited writer finds a byte past ASCII eight bytes at a time
#     (wt_any_high()); no test had such a cell of eight bytes or more, so
#     skipping the block check left "Müller-Lüdenscheid" in Latin-1;
#   * the .tex and .xlsx writers reuse one scratch SV for every such cell and
#     clear its UTF-8 flag first; no table had two such cells, so dropping that
#     clear went unnoticed, and the second cell was written in Latin-1;
#   * undef_val is a field whose number flag must be cleared, or a number in
#     the row before leaves it set, and a Latin-1 undef_val is written raw.
#
# Hand-written: R's write.table() writes a string in its declared encoding and
# pandas' to_csv() writes str, so neither has a byte string to test.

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

sub bytes_of {
	my $s = shift;
	utf8::downgrade($s);    # a byte string, as read from a Latin-1 file
	return $s;
}
sub utf8_of {
	my $s = shift;
	utf8::encode($s);
	return $s;
}
sub slurp {
	my $f = shift;
	open my $fh, '<:raw', $f or die "cannot read $f: $!";
	local $/;
	return <$fh>;
}

# [the cell's characters, why]; each is written as Latin-1 bytes
my @cell = (
	[ "M\x{FC}ller-L\x{FC}denscheid", 'a high byte in the first eight' ],
	[ "\x{E9}t\x{E9}",                'shorter than eight' ],
	[ "\x{E9}\x{E8}\x{E0}",           'every byte high' ],
	[ "abcdefg\x{E9}",                'the high byte is the eighth' ],
	[ "abcdefgh\x{E9}",               'the high byte is past the first eight' ],
	[ "abcdefghijklmno\x{FF}",        'the high byte ends the second eight' ],
	[ "\x{80}x",                      'the lowest byte past ASCII' ],
);
my @aoa = ([qw(n s)], map { [ $_, bytes_of($cell[$_][0]) ] } 0 .. $#cell);

# ---- delimited --------------------------------------------------------------
{
	my $f = "$dir/l.csv";
	write_table(\@aoa, $f, quiet => 1);
	my $want = nl("n,s\n" . join('', map { "$_," . utf8_of($cell[$_][0]) . "\n" } 0 .. $#cell));
	is(slurp($f), $want, 'csv: every Latin-1 cell is written as UTF-8');
	my @lines = split /\Q$NL\E/, slurp($f);
	for my $i (0 .. $#cell) {
		is($lines[$i + 1], "$i," . utf8_of($cell[$i][0]), "csv: $cell[$i][1]");
	}
	# Valid UTF-8 bytes are written as they stand, not encoded a second time.
	write_table([ ['s'], ["caf\xc3\xa9 cr\xc3\xa8me br\xc3\xbbl\xc3\xa9e"] ], $f, quiet => 1);
	is(slurp($f), nl("s\ncaf\xc3\xa9 cr\xc3\xa8me br\xc3\xbbl\xc3\xa9e\n"), 'csv: UTF-8 bytes are left as they are');
}

# undef_val after a number in the same column
{
	my $f = "$dir/u.csv";
	write_table([ ['a'], [7], [undef], [8], [undef] ], $f, quiet => 1, undef_val => bytes_of("n\x{E9}ant"));
	is(slurp($f), nl("a\n7\nn\xc3\xa9ant\n8\nn\xc3\xa9ant\n"), 'csv: a Latin-1 undef_val after a number is UTF-8');
}

# ---- LaTeX ------------------------------------------------------------------
{
	my $f = "$dir/l.tex";
	write_table(\@aoa, $f, quiet => 1, tex_bold_1st_col => 0);
	my $t = slurp($f);
	for my $i (0 .. $#cell) {
		my $want = nl("$i & " . utf8_of($cell[$i][0]) . "\\\\\n");
		ok(index($t, $want) >= 0, "tex: $cell[$i][1]") or diag $t;
	}
}

# ---- .xlsx --------------------------------------------------------------------
SKIP: {
	skip 'IO::Uncompress::Unzip (core) is needed', 2 * @cell unless eval { require IO::Uncompress::Unzip; 1 };
	my $f = "$dir/l.xlsx";
	write_table(\@aoa, $f, quiet => 1);
	my $z = IO::Uncompress::Unzip->new($f, Name => 'xl/worksheets/sheet1.xml') or die "no sheet1 in $f";
	my ($xml, $buf) = ('', '');
	$xml .= $buf while $z->read($buf) > 0;
	$z->close;
	my $back = read_table($f, output_type => 'aoa');
	for my $i (0 .. $#cell) {
		ok(index($xml, '<t xml:space="preserve">' . utf8_of($cell[$i][0]) . '</t>') >= 0,
			"xlsx: $cell[$i][1], as UTF-8 in the sheet");
		is($back->[$i + 1][1], $cell[$i][0], "xlsx: $cell[$i][1], read back");
	}
}

done_testing();
