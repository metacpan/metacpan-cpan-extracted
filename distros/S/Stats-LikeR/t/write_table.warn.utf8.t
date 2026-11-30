#!/usr/bin/env perl

# write_table()'s warnings that quote the caller's text -- a worksheet name, a
# row_names column -- when that text holds characters past U+00FF.
#
# Up to 0.3501 the XS passed such a message to warn() as characters. With no
# __WARN__ handler, perl's own print of it then warned "Wide character in
# subroutine entry", which the caller's use warnings FATAL => 'all' made a die:
# write_table() died after writing the file, and the real warning was lost.
# Found by reading back Excel::Writer::XLSX 1.16's regression workbooks and
# checking its t/workbook/workbook_check_sheetname.t UTF-16 length cases (16
# U+1F600 characters are over 31 units); the rest is this module's own
# behavior, so the cases are hand-written. The warnings now reach STDERR, and a
# __WARN__ handler, as UTF-8 bytes, as _warn_text() in LikeR.pm writes the perl
# side's.
#
# Each call runs with no __WARN__ handler and STDERR sent to a file, since a
# handler alone would have hidden the bug.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use File::Temp 'tempdir';
use Stats::LikeR qw(write_table);

my $dir = tempdir(CLEANUP => 1);
my $seq = 0;
sub path { "$dir/f" . $seq++ . '.' . $_[0] }

# Run $code with STDERR in a file; return (whether it lived, $@, the bytes
# written to STDERR).
sub stderr_of {
	my ($code) = @_;
	my $log = path('log');
	open my $saved, '>&', \*STDERR or die "cannot dup STDERR: $!";
	open STDERR, '>:raw', $log or die "cannot write $log: $!";
	my $lived = eval { $code->(); 1 };
	my $err = $@;
	open STDERR, '>&', $saved or die "cannot restore STDERR: $!";
	open my $fh, '<:raw', $log or die "cannot read $log: $!";
	local $/;
	my $text = <$fh>;
	close $fh;
	return ($lived, $err, $text // '');
}

sub utf8_bytes { my ($s) = @_; utf8::encode($s); return $s }

my $alpha = "\x{3B1}\x{3B2}";
my $smile = "\x{1F600}" x 16;	# 16 characters, 32 UTF-16 units

# [ what, data, extra options, file extension, the warning expected ]
my @cases = (
	[ 'a worksheet name over 31 UTF-16 units', { $smile => [ ['x'], [1] ] }, [], 'xlsx',
		"write_table: worksheet name '" . utf8_bytes($smile) . "' is more than 31 characters" ],
	[ 'a worksheet name over 31 characters', { ($alpha x 16) => [ ['x'], [1] ] }, [], 'xlsx',
		"write_table: worksheet name '" . utf8_bytes($alpha x 16) . "' is more than 31 characters" ],
	[ 'an unnamed column in a non-Latin-1 worksheet', { $alpha => [ [ 'a', '' ], [ 1, 2 ] ] }, [], 'xlsx',
		utf8_bytes($alpha) ],
	[ 'a non-Latin-1 row_names missing from a row, as .csv', [ { a => 1 }, { $alpha => 'x', a => 2 } ],
		[ row_names => $alpha ], 'csv', "has no '" . utf8_bytes($alpha) . "' (row_names)" ],
	[ 'a non-Latin-1 row_names missing from a row, as .xlsx', [ { a => 1 }, { $alpha => 'x', a => 2 } ],
		[ row_names => $alpha ], 'xlsx', "has no '" . utf8_bytes($alpha) . "' (row_names)" ],
);

for my $c (@cases) {
	my ($what, $data, $opt, $ext, $want) = @$c;
	my $f = path($ext);
	my ($lived, $err, $text) = stderr_of(sub { write_table($data, $f, quiet => 1, @$opt) });
	ok( $lived, "$what: write_table returns under FATAL warnings" ) or diag $err;
	ok( -s $f, "$what: the file is written" );
	unlike( $text, qr/Wide character/, "$what: no 'Wide character' warning" );
	ok( index($text, $want) >= 0, "$what: the warning reaches STDERR as UTF-8" )
		or diag $text;
}

# A __WARN__ handler gets the same bytes.
{
	my @w;
	local $SIG{__WARN__} = sub { push @w, @_ };
	write_table({ $smile => [ ['x'], [1] ] }, path('xlsx'), quiet => 1);
	is( scalar @w, 1, 'a handler gets one warning' );
	ok( !utf8::is_utf8($w[0]), 'the handler gets bytes' );
	ok( index($w[0], "worksheet name '" . utf8_bytes($smile) . "'") >= 0, 'the bytes are the name in UTF-8' );
}

# A Latin-1 name, which the writer upgrades to UTF-8, warns as UTF-8 too: it
# used to reach STDERR as Latin-1 bytes.
{
	my $e = "\x{E9}" x 32;
	my ($lived, $err, $text) = stderr_of(sub { write_table({ $e => [ ['x'], [1] ] }, path('xlsx'), quiet => 1) });
	ok( $lived, 'a long Latin-1 name returns' ) or diag $err;
	ok( index($text, "worksheet name '" . utf8_bytes($e) . "'") >= 0, 'and is warned about in UTF-8' )
		or diag $text;
}

done_testing;
