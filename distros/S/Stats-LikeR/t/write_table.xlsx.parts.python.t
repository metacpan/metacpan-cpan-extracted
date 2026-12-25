#!/usr/bin/env perl
# write_table()'s .xlsx output, part by part: every XML member of four
# workbooks is compared byte for byte with what it was frozen as, checked to
# be well-formed (each start tag closed, in order), and checked against the
# CRC-32 its zip header gives.
#
# Up to 0.3507 the .xlsx tests read a workbook back through read_table(),
# which is lenient: a mutation analysis of write_table() (2026-12-19) found
# that deleting "<sheetData>", "</row>", "</sheetData></worksheet>", a
# worksheet's [Content_Types].xml entry or a sheet's r:id from workbook.xml
# failed no test, nor did changing the pane XML of frozen rows and columns,
# the _xHHHH_ escaping of a '_' at the edges of the hex digits, or the
# surrogate test that must leave Hangul (U+D000 to U+D7FF, ED 80..9F in UTF-8)
# alone.
#
# Provenance.  The parts in __DATA__ are this module's own output, written by
# write_table() at 0.3508 with the provenance fixed (see "fixed provenance"
# below, so docProps/core.xml does not depend on who runs the test) and frozen
# with
#
#   perl -Iblib/lib -Iblib/arch t/write_table.xlsx.parts.python.t --dump DIR > parts.txt
#
# which writes the four workbooks into DIR and prints the parts in the
# __DATA__ format.  Those workbooks were then checked with
# t/write_table.xlsx.parts.python.py (Python 3.14, xml.etree.ElementTree and
# openpyxl 3.1.5, 2026-12-19): every member parsed, zipfile.testzip() found no
# bad CRC, and openpyxl loaded each workbook with the sheet names, freeze
# panes, document creator and description, and cell types and values below
# (%openpyxl).  openpyxl does not decode _xHHHH_ escapes, so it shows them as
# written; Excel and LibreOffice decode them.  The test never calls python.
#
# Hand-written cases: neither R's write.table() nor pandas' to_excel() tests
# the XML its writer produces part by part.

require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp qw(tempdir);
use Test::More;
use Stats::LikeR qw(write_table read_table);

my $have_zlib = eval { require Compress::Raw::Zlib; 1 };

sub parts_cases {
	my $ctl = "a\x01b\rc\td\ne";
	# noncharacters: perl before 5.14 calls a literal "\x{FFFE}" illegal, and
	# FATAL warnings make that a die
	my ($fffe, $ffff, $top) = do { no warnings; (chr 0xFFFE, chr 0xFFFF, chr 0x10FFFF) };
	return (
		# One sheet, every kind of text the writer escapes or leaves alone.
		text => [ [
			[qw(k v)],
			[ 'meta',    q{& < > " '} ],
			[ 'ctl',     $ctl ],
			[ 'xopen',   '_x09aF_' ],		# a literal escape: its '_' is escaped
			[ 'xlow',    '_x/000_ _x:000_ _x@000_' ],	# just outside 0-9 and below A
			[ 'xhigh',   '_xG000_ _x`000_ _xg000_' ],	# just outside A-F and a-f
			[ 'xupper',  '_X0041_' ],		# upper-case X opens nothing
			[ 'xshort',  '_x004' ],
			[ 'xthenc',  "_x0041\x02" ],		# an escaped character closes it
			[ 'nonchar', $fffe . $ffff ],
			[ 'hangul',  "\x{D000}\x{D7A3}\x{D7FF}" ],	# ED 80..9F: not surrogates
			[ 'top',     $top ],		# the last code point an .xlsx holds
			[ 'greek',   "\x{394}\x{3B1}" ],
		], [ xlsx_freeze_rows => 1, xlsx_freeze_cols => 1 ] ],
		# Numbers: held and as strings, at the edges of Excel's range.
		numbers => [ [
			[qw(k v w)],
			[ 'h1e307',   1e307,  7 ],
			[ 'h1e308',   1e308,  undef ],		# undef_val '007' after a number in w
			[ 'h1e-307',  1e-307, 8 ],
			[ 'h2e-308',  2e-308, undef ],
			[ 'hneg',     -1e307, -2 ],
			[ 's1e-307',  '0.' . ('0' x 306) . '1', '1' ],
			[ 's1e-308',  '0.' . ('0' x 307) . '1', '12' ],
			[ 'sdigits',  '123456789012345', '1234567890123456' ],
			[ 'szero',    '0', '-0' ],
			[ 'sneg',     '-7', '-007' ],
		], [ undef_val => '007', xlsx_freeze_rows => 0 ] ],
		# A row longer than the header, and an AoH whose rows differ.
		ragged => [ [ [qw(a b)], [ 1, 2, 3 ], [4] ], [ xlsx_freeze_rows => 0, xlsx_freeze_cols => 2 ] ],
		# A workbook: sheets in sorted order, each a different shape.
		book => [ {
			'c'     => [ { x => 1, y => 'p' }, { x => 2 } ],
			'B'     => { col1 => [ 1, 2 ], col2 => [ 'u', 'v' ] },
			'A 1'   => [ [qw(h1 h2)], [ 'r', 's' ] ],
			"\x{C4}" => { r1 => { c => 1 }, r2 => { c => 2 } },
		}, [ xlsx_comment => [ 'first', 'a <b> & "c"' ] ] ],
	);
}

# The parts of the workbook $file, in archive order: [name, content, CRC-32],
# read from the zip structure directly (PKWARE APPNOTE 6.3.10, sections
# 4.3.7, 4.3.12 and 4.3.16): the end-of-central-directory record, each central
# directory entry, and the local header and data it points at.  Every member
# must be STORED (method 0) with its local header agreeing with its central
# entry, or the test dies saying where.  IO::Uncompress::Unzip is not used:
# the 2.020 that perl 5.10.1 ships never ends a nextStream() loop over these.
sub parts {
	my $file = shift;
	open my $fh, '<:raw', $file or die "cannot read $file: $!";
	my $zip = do { local $/; <$fh> };
	close $fh;
	my $eocd = rindex $zip, "PK\x05\x06";
	die "$file: no end of central directory" if $eocd < 0;
	my (undef, $disk, $cd_disk, $n_disk, $n, $cd_size, $cd_off, $comment) =
		unpack 'a4 v v v v V V v', substr($zip, $eocd, 22);
	die "$file: end record: disk $disk/$cd_disk, $n_disk of $n entries, comment $comment"
		if $disk || $cd_disk || $n_disk != $n || $comment || $eocd + 22 != length $zip;
	die "$file: the central directory is not where the end record says" if $cd_off + $cd_size != $eocd;
	my @p;
	my $at = $cd_off;
	for (1 .. $n) {
		my ($sig, undef, $need, $flags, $method, undef, undef, $crc, $csize, $usize, $nlen, $xlen, $clen, undef, undef, undef, $off) =
			unpack 'a4 v v v v v v V V V v v v v v V V', substr($zip, $at, 46);
		die "$file: bad central entry at $at" unless $sig eq "PK\x01\x02";
		my $name = substr $zip, $at + 46, $nlen;
		$at += 46 + $nlen + $xlen + $clen;
		my ($lsig, $lneed, $lflags, $lmethod, undef, undef, $lcrc, $lcsize, $lusize, $lnlen, $lxlen) =
			unpack 'a4 v v v v v V V V v v', substr($zip, $off, 30);
		die "$file $name: bad local header" unless $lsig eq "PK\x03\x04";
		die "$file $name: not STORED" if $method || $lmethod;
		die "$file $name: local header and central entry differ"
			unless substr($zip, $off + 30, $lnlen) eq $name && $lcrc == $crc && $lcsize == $csize
				&& $lusize == $usize && $csize == $usize && $lneed == $need && $lflags == $flags;
		push @p, [ $name, substr($zip, $off + 30 + $lnlen + $lxlen, $csize), $crc ];
	}
	die "$file: the central directory is longer than its entries" if $at != $eocd;
	return @p;
}

# Is $xml well-formed as far as its tags go: one root, every start tag closed
# by its own end tag, in order?  Comments, CDATA and DOCTYPEs are not written,
# and are refused.  Returns '' or the first fault.
sub tag_fault {
	my $xml = shift;
	$xml =~ s/\A<\?xml [^>]*\?>// or return 'no XML declaration';
	my @open;
	my $roots = 0;
	while ($xml =~ /<([^>]*)>/g) {
		my $t = $1;
		return "unsupported markup <$t>" if $t =~ /\A[!?]/;
		if ($t =~ m{\A/([\w:]+)\z}) {
			return "</$1> closes <" . ($open[-1] // 'nothing') . '>' unless @open && $open[-1] eq $1;
			pop @open;
			next;
		}
		my ($name) = $t =~ /\A([\w:]+)/ or return "bad tag <$t>";
		$roots++ unless @open;
		push @open, $name unless $t =~ m{/\z};
	}
	return 'unclosed <' . join('><', @open) . '>' if @open;
	return "$roots root elements" if $roots != 1;
	(my $text = $xml) =~ s/<[^>]*>//g;
	return 'a bare < or >' if $text =~ /[<>]/;
	return 'a bare &' if $text =~ /&(?!(?:amp|lt|gt|quot|apos);)/;
	return '';
}

# fixed provenance: the script path and the user, host and version lines are
# the machine's, so they are replaced by values that carry UTF-8 bytes, which
# the writer must mark as text (sys_bytes_as_text()) and write as é.
sub write_cases {
	my ($dir) = @_;
	no warnings 'redefine';
	local *Stats::LikeR::_script_path = sub { "/data/caf\xc3\xa9/make.pl" };
	local *Stats::LikeR::_xlsx_provenance = sub {
		("jos\xc3\xa9", "user: jos\xc3\xa9\nhost: h1\nperl: v5.x\nStats::LikeR: X");
	};
	my %case = parts_cases();
	my (%file, @warn);
	local $SIG{__WARN__} = sub { push @warn, $_[0] };
	for my $name (sort keys %case) {
		$file{$name} = "$dir/$name.xlsx";
		write_table($case{$name}[0], $file{$name}, quiet => 1, @{ $case{$name}[1] });
	}
	return (\%file, \@warn);
}

if (@ARGV == 2 && $ARGV[0] eq '--dump') {
	my ($file) = write_cases($ARGV[1]);
	binmode STDOUT, ':raw';
	for my $name (sort keys %$file) {
		print "=== $name $_->[0]\n$_->[1]\n" for parts($file->{$name});
	}
	exit 0;
}

plan skip_all => 'Compress::Raw::Zlib (core) is needed' unless $have_zlib;

my %want;
{
	binmode DATA, ':raw';
	my $data = do { local $/; <DATA> };
	my @chunk = split /^=== (\S+) (.+)\n/m, $data;
	shift @chunk;
	while (my ($book, $member, $xml) = splice @chunk, 0, 3) {
		$xml =~ s/\n\z//;
		push @{ $want{$book} }, [ $member, $xml ];
	}
}

my $dir = tempdir(CLEANUP => 1);
my ($file, $warn) = write_cases($dir);

is(scalar @$warn, 2, 'two warnings, both about the data');
# a warning is UTF-8 bytes (wt_warn()), so the sheet name is C3 84
like($warn->[0] // '', qr/^write_table: sheet '\xc3\x84': the row-name column \(column 1\) of '.*book\.xlsx' has no name/,
	"the HoH sheet's unnamed key column is warned about, naming its sheet");
like($warn->[1] // '', qr/^write_table: 1 data row of '.*ragged\.xlsx' has more cells than the header's 2/,
	'the long row is warned about');

for my $book (sort keys %want) {
	my @got = parts($file->{$book});
	is_deeply([ map { $_->[0] } @got ], [ map { $_->[0] } @{ $want{$book} } ], "$book: the members, in order");
	my %w = map { ($_->[0] => $_->[1]) } @{ $want{$book} };
	for my $p (@got) {
		my ($member, $xml, $crc) = @$p;
		is($xml, $w{$member}, "$book $member: as frozen");
		is(tag_fault($xml), '', "$book $member: well-formed");
		is($crc, Compress::Raw::Zlib::crc32($xml), "$book $member: the CRC-32 in its header is its own");
	}
}

# What openpyxl 3.1.5 read from each workbook (t/write_table.xlsx.parts.python.py):
# [sheet, freeze pane, rows of [data type, value]], data type 's' for a string
# and 'n' for a number or an empty cell.  The cell types are read here from the
# sheet XML: t="inlineStr" is a string, and a <v> alone a number.
my %openpyxl = (
	book => [
		[ 'A 1', 'A2', [ [ s => 'h1' ], [ s => 'h2' ] ], [ [ s => 'r' ], [ s => 's' ] ] ],
		[ 'B',   'A2', [ [ s => 'col1' ], [ s => 'col2' ] ], [ [ n => 1 ], [ s => 'u' ] ], [ [ n => 2 ], [ s => 'v' ] ] ],
		[ 'c',   'A2', [ [ s => 'x' ], [ s => 'y' ] ], [ [ n => 1 ], [ s => 'p' ] ], [ [ n => 2 ], [ n => undef ] ] ],
		[ "\x{C4}", 'A2', [ [ n => undef ], [ s => 'c' ] ], [ [ s => 'r1' ], [ n => 1 ] ], [ [ s => 'r2' ], [ n => 2 ] ] ],
	],
	numbers => [ [ 'Sheet1', undef,
		[ [ s => 'k' ],       [ s => 'v' ],      [ s => 'w' ] ],
		[ [ s => 'h1e307' ],  [ n => '1e+307' ], [ n => 7 ] ],
		[ [ s => 'h1e308' ],  [ s => '1e+308' ], [ s => '007' ] ],
		[ [ s => 'h1e-307' ], [ n => '1e-307' ], [ n => 8 ] ],
		[ [ s => 'h2e-308' ], [ s => '2e-308' ], [ s => '007' ] ],
		[ [ s => 'hneg' ],    [ n => '-1e+307' ], [ n => -2 ] ],
		[ [ s => 's1e-307' ], [ n => '0.' . ('0' x 306) . '1' ], [ n => 1 ] ],
		[ [ s => 's1e-308' ], [ s => '0.' . ('0' x 307) . '1' ], [ n => 12 ] ],
		[ [ s => 'sdigits' ], [ n => '123456789012345' ], [ s => '1234567890123456' ] ],
		[ [ s => 'szero' ],   [ n => 0 ],        [ s => '-0' ] ],
		[ [ s => 'sneg' ],    [ n => -7 ],       [ s => '-007' ] ],
	] ],
	ragged => [ [ 'Sheet1', 'C1',
		[ [ s => 'a' ], [ s => 'b' ], [ n => undef ] ],
		[ [ n => 1 ], [ n => 2 ], [ n => 3 ] ],
		[ [ n => 4 ], [ n => undef ], [ n => undef ] ],
	] ],
);
# openpyxl's freeze pane: the top-left cell of the pane that scrolls, from
# <pane topLeftCell=...>, none without a pane.
for my $book (sort keys %openpyxl) {
	my %part = map { ($_->[0] => $_->[1]) } parts($file->{$book});
	my @names = $part{'xl/workbook.xml'} =~ /<sheet name="([^"]*)"/g;
	utf8::decode($_) for @names;
	is_deeply(\@names, [ map { $_->[0] } @{ $openpyxl{$book} } ], "$book: the sheet names and their order");
	for my $s (0 .. $#{ $openpyxl{$book} }) {
		my ($sheet, $pane, @rows) = @{ $openpyxl{$book}[$s] };
		my $xml = $part{ 'xl/worksheets/sheet' . ($s + 1) . '.xml' };
		my ($top) = $xml =~ /<pane [^>]*topLeftCell="([^"]+)"/;
		is($top, $pane, "$book '$sheet': the frozen pane");
		my @got;
		for my $row ($xml =~ m{<row r="\d+">(.*?)</row>}gs) {
			my @cells;
			for my $c ($row =~ m{(<c [^>]*/>|<c [^>]*>.*?</c>)}gs) {
				# an empty cell is not written: place each by its column letters
				my ($letters) = $c =~ /r="([A-Z]+)\d+"/;
				my $col = 0;
				$col = $col * 26 + ord($_) - ord('A') + 1 for split //, $letters;
				push @cells, [ n => undef ] while @cells < $col - 1;
				if ($c =~ /t="inlineStr"/) {
					my ($t) = $c =~ m{<t[^>]*>(.*?)</t>}s;
					$t =~ s/&lt;/</g; $t =~ s/&gt;/>/g; $t =~ s/&quot;/"/g; $t =~ s/&apos;/'/g; $t =~ s/&amp;/&/g;
					utf8::decode($t);
					push @cells, [ s => $t ];
				} else {
					my ($v) = $c =~ m{<v>(.*?)</v>};
					push @cells, [ n => $v ];
				}
			}
			push @got, \@cells;
		}
		# openpyxl pads a row with empty cells to the sheet's width
		my $width = 0;
		for (@rows) { $width = @$_ if @$_ > $width }
		for my $r (@got) { push @$r, [ n => undef ] while @$r < $width }
		# openpyxl's number is a Python number; compare the text as a number
		for my $i (0 .. $#rows) {
			for my $j (0 .. $#{ $rows[$i] }) {
				my ($wt, $wv) = @{ $rows[$i][$j] };
				my ($gt, $gv) = @{ $got[$i][$j] // [] };
				$gv += 0 if defined $gv && defined $gt && $gt eq 'n' && length $gv < 25;
				$wv += 0 if defined $wv && $wt eq 'n' && length $wv < 25;
				$got[$i][$j] = [ $gt, $gv ];
				$rows[$i][$j] = [ $wt, $wv ];
			}
		}
		is_deeply(\@got, \@rows, "$book '$sheet': each cell's type and value, as openpyxl read them");
	}
}

# Every other part reads back through read_table() as the table written.
{
	my $t = read_table($file->{text}, output_type => 'aoa');
	my %case = parts_cases();
	is_deeply($t, $case{text}[0], 'text: read_table() reads back every string as written');
}

# The tag check itself finds the faults the writer must not make.
is(tag_fault('<?xml version="1.0"?><a><b></a></b>'), '</a> closes <b>', 'tag_fault: a crossed end tag');
is(tag_fault('<?xml version="1.0"?><a><b/>'), 'unclosed <a>', 'tag_fault: an unclosed element');
is(tag_fault('<?xml version="1.0"?><a>x & y</a>'), 'a bare &', 'tag_fault: an unescaped &');
is(tag_fault('<?xml version="1.0"?><a/><b/>'), '2 root elements', 'tag_fault: two roots');

done_testing();

__DATA__
=== book [Content_Types].xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet4.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
=== book _rels/.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
=== book docProps/core.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:creator>josé</dc:creator><cp:lastModifiedBy>josé</cp:lastModifiedBy><dc:description>written by /data/café/make.pl
user: josé
host: h1
perl: v5.x
Stats::LikeR: X
first
a &lt;b&gt; &amp; &quot;c&quot;</dc:description></cp:coreProperties>
=== book xl/workbook.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="A 1" sheetId="1" r:id="rId1"/><sheet name="B" sheetId="2" r:id="rId2"/><sheet name="c" sheetId="3" r:id="rId3"/><sheet name="Ä" sheetId="4" r:id="rId4"/></sheets></workbook>
=== book xl/_rels/workbook.xml.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet3.xml"/><Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet4.xml"/></Relationships>
=== book xl/worksheets/sheet1.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">h1</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">h2</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t xml:space="preserve">r</t></is></c><c r="B2" t="inlineStr"><is><t xml:space="preserve">s</t></is></c></row></sheetData></worksheet>
=== book xl/worksheets/sheet2.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">col1</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">col2</t></is></c></row><row r="2"><c r="A2"><v>1</v></c><c r="B2" t="inlineStr"><is><t xml:space="preserve">u</t></is></c></row><row r="3"><c r="A3"><v>2</v></c><c r="B3" t="inlineStr"><is><t xml:space="preserve">v</t></is></c></row></sheetData></worksheet>
=== book xl/worksheets/sheet3.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">x</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">y</t></is></c></row><row r="2"><c r="A2"><v>1</v></c><c r="B2" t="inlineStr"><is><t xml:space="preserve">p</t></is></c></row><row r="3"><c r="A3"><v>2</v></c></row></sheetData></worksheet>
=== book xl/worksheets/sheet4.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews><sheetData><row r="1"><c r="B1" t="inlineStr"><is><t xml:space="preserve">c</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t xml:space="preserve">r1</t></is></c><c r="B2"><v>1</v></c></row><row r="3"><c r="A3" t="inlineStr"><is><t xml:space="preserve">r2</t></is></c><c r="B3"><v>2</v></c></row></sheetData></worksheet>
=== numbers [Content_Types].xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
=== numbers _rels/.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
=== numbers docProps/core.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:creator>josé</dc:creator><cp:lastModifiedBy>josé</cp:lastModifiedBy><dc:description>written by /data/café/make.pl
user: josé
host: h1
perl: v5.x
Stats::LikeR: X</dc:description></cp:coreProperties>
=== numbers xl/workbook.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
=== numbers xl/_rels/workbook.xml.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
=== numbers xl/worksheets/sheet1.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">k</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">v</t></is></c><c r="C1" t="inlineStr"><is><t xml:space="preserve">w</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t xml:space="preserve">h1e307</t></is></c><c r="B2"><v>1e+307</v></c><c r="C2"><v>7</v></c></row><row r="3"><c r="A3" t="inlineStr"><is><t xml:space="preserve">h1e308</t></is></c><c r="B3" t="inlineStr"><is><t xml:space="preserve">1e+308</t></is></c><c r="C3" t="inlineStr"><is><t xml:space="preserve">007</t></is></c></row><row r="4"><c r="A4" t="inlineStr"><is><t xml:space="preserve">h1e-307</t></is></c><c r="B4"><v>1e-307</v></c><c r="C4"><v>8</v></c></row><row r="5"><c r="A5" t="inlineStr"><is><t xml:space="preserve">h2e-308</t></is></c><c r="B5" t="inlineStr"><is><t xml:space="preserve">2e-308</t></is></c><c r="C5" t="inlineStr"><is><t xml:space="preserve">007</t></is></c></row><row r="6"><c r="A6" t="inlineStr"><is><t xml:space="preserve">hneg</t></is></c><c r="B6"><v>-1e+307</v></c><c r="C6"><v>-2</v></c></row><row r="7"><c r="A7" t="inlineStr"><is><t xml:space="preserve">s1e-307</t></is></c><c r="B7"><v>0.0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001</v></c><c r="C7"><v>1</v></c></row><row r="8"><c r="A8" t="inlineStr"><is><t xml:space="preserve">s1e-308</t></is></c><c r="B8" t="inlineStr"><is><t xml:space="preserve">0.00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001</t></is></c><c r="C8"><v>12</v></c></row><row r="9"><c r="A9" t="inlineStr"><is><t xml:space="preserve">sdigits</t></is></c><c r="B9"><v>123456789012345</v></c><c r="C9" t="inlineStr"><is><t xml:space="preserve">1234567890123456</t></is></c></row><row r="10"><c r="A10" t="inlineStr"><is><t xml:space="preserve">szero</t></is></c><c r="B10"><v>0</v></c><c r="C10" t="inlineStr"><is><t xml:space="preserve">-0</t></is></c></row><row r="11"><c r="A11" t="inlineStr"><is><t xml:space="preserve">sneg</t></is></c><c r="B11"><v>-7</v></c><c r="C11" t="inlineStr"><is><t xml:space="preserve">-007</t></is></c></row></sheetData></worksheet>
=== ragged [Content_Types].xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
=== ragged _rels/.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
=== ragged docProps/core.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:creator>josé</dc:creator><cp:lastModifiedBy>josé</cp:lastModifiedBy><dc:description>written by /data/café/make.pl
user: josé
host: h1
perl: v5.x
Stats::LikeR: X</dc:description></cp:coreProperties>
=== ragged xl/workbook.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
=== ragged xl/_rels/workbook.xml.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
=== ragged xl/worksheets/sheet1.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane xSplit="2" topLeftCell="C1" activePane="topRight" state="frozen"/><selection pane="topRight" activeCell="C1" sqref="C1"/></sheetView></sheetViews><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">a</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">b</t></is></c></row><row r="2"><c r="A2"><v>1</v></c><c r="B2"><v>2</v></c><c r="C2"><v>3</v></c></row><row r="3"><c r="A3"><v>4</v></c></row></sheetData></worksheet>
=== text [Content_Types].xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>
=== text _rels/.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>
=== text docProps/core.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:creator>josé</dc:creator><cp:lastModifiedBy>josé</cp:lastModifiedBy><dc:description>written by /data/café/make.pl
user: josé
host: h1
perl: v5.x
Stats::LikeR: X</dc:description></cp:coreProperties>
=== text xl/workbook.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
=== text xl/_rels/workbook.xml.rels
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
=== text xl/worksheets/sheet1.xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane xSplit="1" ySplit="1" topLeftCell="B2" activePane="bottomRight" state="frozen"/><selection pane="bottomRight" activeCell="B2" sqref="B2"/></sheetView></sheetViews><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve">k</t></is></c><c r="B1" t="inlineStr"><is><t xml:space="preserve">v</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t xml:space="preserve">meta</t></is></c><c r="B2" t="inlineStr"><is><t xml:space="preserve">&amp; &lt; &gt; &quot; &apos;</t></is></c></row><row r="3"><c r="A3" t="inlineStr"><is><t xml:space="preserve">ctl</t></is></c><c r="B3" t="inlineStr"><is><t xml:space="preserve">a_x0001_b_x000D_c	d
e</t></is></c></row><row r="4"><c r="A4" t="inlineStr"><is><t xml:space="preserve">xopen</t></is></c><c r="B4" t="inlineStr"><is><t xml:space="preserve">_x005F_x09aF_</t></is></c></row><row r="5"><c r="A5" t="inlineStr"><is><t xml:space="preserve">xlow</t></is></c><c r="B5" t="inlineStr"><is><t xml:space="preserve">_x/000_ _x:000_ _x@000_</t></is></c></row><row r="6"><c r="A6" t="inlineStr"><is><t xml:space="preserve">xhigh</t></is></c><c r="B6" t="inlineStr"><is><t xml:space="preserve">_xG000_ _x`000_ _xg000_</t></is></c></row><row r="7"><c r="A7" t="inlineStr"><is><t xml:space="preserve">xupper</t></is></c><c r="B7" t="inlineStr"><is><t xml:space="preserve">_X0041_</t></is></c></row><row r="8"><c r="A8" t="inlineStr"><is><t xml:space="preserve">xshort</t></is></c><c r="B8" t="inlineStr"><is><t xml:space="preserve">_x004</t></is></c></row><row r="9"><c r="A9" t="inlineStr"><is><t xml:space="preserve">xthenc</t></is></c><c r="B9" t="inlineStr"><is><t xml:space="preserve">_x005F_x0041_x0002_</t></is></c></row><row r="10"><c r="A10" t="inlineStr"><is><t xml:space="preserve">nonchar</t></is></c><c r="B10" t="inlineStr"><is><t xml:space="preserve">_xFFFE__xFFFF_</t></is></c></row><row r="11"><c r="A11" t="inlineStr"><is><t xml:space="preserve">hangul</t></is></c><c r="B11" t="inlineStr"><is><t xml:space="preserve">퀀힣퟿</t></is></c></row><row r="12"><c r="A12" t="inlineStr"><is><t xml:space="preserve">top</t></is></c><c r="B12" t="inlineStr"><is><t xml:space="preserve">􏿿</t></is></c></row><row r="13"><c r="A13" t="inlineStr"><is><t xml:space="preserve">greek</t></is></c><c r="B13" t="inlineStr"><is><t xml:space="preserve">Δα</t></is></c></row></sheetData></worksheet>
