#!/usr/bin/env perl
# read_table: the bugs its second mutation analysis found in 0.3509, fixed in
# 0.3510: quotes in comments and skipped rows, commented-out headers, a second
# quoted part of a field, names past ASCII, separators and line ends.
#
# Provenance. A case marked R is what R 4.6.2 gives for the same bytes with
#   read.csv(f, colClasses = "character", comment.char = "#", skip = n)
# and one marked pandas what pandas 3.0.4 gives with
#   pd.read_csv(f, dtype=str, comment="#", skiprows=n, sep=sep)
# each run on 2026-12-27 and frozen here. Where R turns a CR inside a quoted cell
# into an LF, the pandas value is used, as read_table keeps the file's bytes.
# The texts are not in either suite; the rules they test are those of
#   pandas tests/io/parser/test_textreader.py test_cr_delimited,
#   tests/io/parser/test_comments.py test_comment_first_line and
#   tests/io/parser/test_skiprows.py test_skiprows_infield_quote, and of
#   R src/main/scan.c fillBuffer(), whose sepchar branch opens a quoted part
#   wherever a quote stands in a field.
# A case marked README is a promise of read_table's own documentation, about
# something neither R nor pandas does (a commented-out header, a hash of hashes
# from a sheet with blank rows, the separator picked by a compressed name).
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use File::Temp ();
use File::Spec ();
use Stats::LikeR qw(read_table write_table);

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $n   = 0;

sub fixture {
	my ($text, $name) = @_;
	my $f = File::Spec->catfile($dir, 'f' . $n++ . '.' . ($name // 'csv'));
	open my $fh, '>', $f or die "$f: $!";
	binmode $fh;
	print {$fh} $text;
	close $fh or die "$f: $!";
	return $f;
}

# the table, or "died: ..."; and the warnings
sub rd {
	my ($file, %opt) = @_;
	my @w;
	local $SIG{__WARN__} = sub { push @w, @_ };
	my $r = eval { read_table($file, 'output_type' => 'aoa', %opt) };
	$r = "died: $@" unless defined $r;
	return ($r, \@w);
}

# the same with the rows kept in the perl closure, which has to agree
sub reads {
	my ($file, $opt, $want, $name) = @_;
	for my $closure (0, 1) {
		my ($got, $w) = rd($file, @$opt, $closure ? (_closure => 1) : ());
		my $as = $closure ? "$name (closure)" : $name;
		is_deeply $got, $want, $as;
		is_deeply $w, [], "$as: no warning";
	}
	return;
}

my $ab = [ ['a', 'b'], [1, 2], [3, 4] ];

# --- the name of an uncompressed file picks the separator: README
reads(fixture("a\tb\n1\t2\n3\t4\n", $_), [], $ab, "plain text named x.$_")
	for qw(tsv.gz tsv.bgz TSV.BZ2);
reads(fixture("a,b\n1,2\n3,4\n", 'csv.gz'), [], $ab, 'plain text named x.csv.gz');
{
	my $vcf = "##fileformat=VCFv4.2\n#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1\n"
	        . "1\t5\t.\tA\tT\t.\tPASS\t.\tGT:DP\t0/1:7\n";
	my ($got) = rd(fixture($vcf, 'vcf.gz'), 'output_type' => 'hoh');
	is ref $got && $got->{'1:5:A:T'}{'S1.DP'}, 7, 'plain text named x.vcf.gz is a VCF';
}

# --- quotes that do not quote, and the line ends: R and pandas
for my $c (
	['a comment, CR',            qq{# 5" pipe\ra,b\r1,2\r3,4\r}, [], $ab],
	['a comment below, CR',      qq{a,b\r1,2\r# 5" pipe\r3,4\r}, [], $ab],
	['a hugging comment, CR',    qq{#5" pipe\ra,b\r1,2\r3,4\r}, [], $ab],
	['a hugging comment, LF',    qq{#5" pipe\na,b\n1,2\n3,4\n}, [], $ab],
	['a comment, LF and a CR in a cell', qq{# 5" pipe\na,b\n1,"x\ry"\n2,z\n}, [],
		[ ['a', 'b'], [1, "x\ry"], [2, 'z'] ]],
	['skiprows => 1, CR',        qq{5" pipe\ra,b\r1,2\r3,4\r}, [skiprows => 1], $ab],
	['skiprows => [1], CR',      qq{a,b\r5" pipe,x\r1,2\r3,4\r}, [skiprows => [1]], $ab],
	['skiprows sub, CR',         qq{5" pipe\ra,b\r1,2\r3,4\r}, [skiprows => sub { !$_[0] }], $ab],
	['a skipped row over two lines, CR', qq{"x\ny",q\ra,b\r1,2\r3,4\r}, [skiprows => 1], $ab],
	['the same, sep a regex',    qq{"x\ny",q\ra,b\r1,2\r3,4\r}, [skiprows => 1, sep => qr/,/], $ab],
	['a byte-order mark first',  qq{\xEF\xBB\xBF# 5" pipe\ra,b\r1,2\r3,4\r}, [], $ab],
	['header => 0, CR',          qq{#5" pipe\r1,2\r#5" pipe\r3,4\r}, [header => 0],
		[ ['V1', 'V2'], [1, 2], [3, 4] ]],
) {
	reads(fixture($c->[1]), $c->[2], $c->[3], "a stray quote in $c->[0]");
}
{
	my $f = fixture(qq{##D="5" x">\r#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\r1\t5\t.\tA\tT\t.\t.\t.\r}, 'vcf');
	reads($f, [], [ [qw(CHROM POS ID REF ALT QUAL FILTER INFO)], [1, 5, '.', 'A', 'T', '.', '.', '.'] ],
		'an odd quote in a VCF meta line, CR');
	# a skip sub is asked once a row, in order, though two scans need the answer
	my @asked;
	rd(fixture(qq{t"\ra,b\r1,"2"\r3,4\r}), skiprows => sub { push @asked, $_[0]; !$_[0] });
	is_deeply \@asked, [0 .. 3], 'a skiprows sub is asked once a row, in order';
}

# --- commented-out headers: README
my $id = [ ['id', 'val'], [1, 2] ];
for my $c (
	['under prose with a comma', "# written by foo, v2\n# id,val\n1,2\n"],
	['under prose',              "# written by foo\n# id,val\n1,2\n"],
	['under a hugging line',     "#written by foo, v2\n# id,val\n1,2\n"],
	['above prose',              "# id,val\n# written by foo\n1,2\n"],
	['above a wider comment',    "# id,val\n# a, b, c\n1,2\n"],
	['under a blank line',       "\n# id,val\n1,2\n"],
	['above a blank line',       "# id,val\n\n1,2\n"],
	['hugging, under prose',     "# by foo, v2\n#id,val\n1,2\n"],
	['CRLF',                     "# by foo, v2\r\n# id,val\r\n1,2\r\n"],
	['CR',                       "# by foo, v2\r# id,val\r1,2\r"],
	['a real header below',      "# by foo, v2\n# x, y\nid,val\n1,2\n"],
) {
	reads(fixture($c->[1]), [], $id, "commented-out header: $c->[0]");
}
reads(fixture("t\n# by foo, v2\n# id,val\n1,2\n"), [skiprows => 1], $id,
	'commented-out header: after skiprows');
reads(fixture("# by foo, v2\n# id,val\n"), [], [ ['id', 'val'] ],
	'commented-out header: no rows');
reads(fixture("# by foo, v2\n# x,y\nr1,1,2\n"), ['auto_row_names' => 'id'],
	[ ['id', 'x', 'y'], ['r1', 1, 2] ], 'commented-out header: auto_row_names');

# --- a second quoted part of a field: R
for my $c (
	['"q"x"y,z",1',  'qxy,z', 1],
	['"q"x"y",z',    'qxy',   'z'],
	['"q""r"s"t",z', 'q"rst', 'z'],
	['"q" "y",z',    'q y',   'z'],
	['x"q"y"r",z',   'xqyr',  'z'],
	['x"q,"y"r,",z', 'xq,yr,', 'z'],
) {
	my ($line, @want) = @$c;
	my $f = fixture("a,b\n$line\n");
	reads($f, [], [ ['a', 'b'], \@want ], "two quoted parts: $line");
	reads($f, [sep => qr/,/], [ ['a', 'b'], \@want ], "two quoted parts, qr/,/: $line");
}
reads(fixture(qq{a b\n"q"x"y z" 1\n}), [sep => qr/\s+/], [ ['a', 'b'], ['qxy z', 1] ],
	'two quoted parts, qr/\s+/');
{
	my ($got, $w) = rd(fixture(qq{a,b\n"q"x"y\nw",z\n}));
	is_deeply $got, [ ['a', 'b'], ["qxy\nw", 'z'] ], 'a second part over two lines';
	is scalar(@$w), 1, '... is warned about, once';
	like $w->[0], qr/in the middle of a field on line 2 .* ran on to line 3/, '... as a mid-field quote';
}

# --- a quote left open in a skipped row
for my $sep (',', qr/,/) {
	my ($got, $w) = rd(fixture(qq{"report\na,b\n1,2\n}), skiprows => 1, sep => $sep);
	is_deeply $got, [], "an open quote in a skipped row takes the file, sep $sep";
	is scalar(@$w), 1, '... with one warning';
	like $w->[0], qr/ends? (?:of file )?inside a quoted field.*'skiprows' leaves out.*start of a field on line 1 /,
		'... that says where';
}

# --- a separator and a marker holding a NUL: pandas
reads(fixture("a\0b\n1\0002\n3\0004\n"), [sep => "\0"], $ab, 'sep => "\0"');
reads(fixture("a|\0|b\n1|\0|2\n3|\0|4\n"), [sep => "|\0|"], $ab, 'sep => "|\0|"');
reads(fixture("#\0 x\na,b\n1,2\n# y,z\n3,4\n"), [comment => "#\0"],
	[ ['a', 'b'], [1, 2], ['# y', 'z'], [3, 4] ], 'comment => "#\0"');

# --- blank rows of a workbook, as a hash of hashes: README
for my $blank (0 .. 3) {
	my $f = File::Spec->catfile($dir, "blank$blank.xlsx");
	{
		open my $save, '>&', \*STDOUT or die $!;	# write_table announces the file
		open STDOUT, '>', File::Spec->devnull or die $!;
		write_table([ ['a', 'b'], ([undef, undef]) x $blank, ['x', 1], ['y', 2] ], $f);
		open STDOUT, '>&', $save or die $!;
	}
	reads($f, ['output_type' => 'hoh', 'auto_row_names' => 1], { x => { b => 1 }, y => { b => 2 } },
		"$blank blank rows, hoh, auto_row_names");
	reads($f, [], [ ['a', 'b'], ([undef, undef]) x $blank, ['x', 1], ['y', 2] ],
		"$blank blank rows, aoa");
}

# --- names past ASCII from the caller; each as characters and as bytes
my ($alpha, $bytes) = ("\x{3b1}", "\xCE\xB1");
{
	my $f = fixture("p,q\n1,2\n3,4\n");
	for my $c ([$alpha, $alpha], [$alpha, $bytes], [$bytes, $alpha], [$bytes, $bytes]) {
		my ($name, $ask) = @$c;
		my $as = join ' then ', map { length == 1 ? 'characters' : 'bytes' } $name, $ask;
		my @names = ('col_names' => [$name, 'b']);
		reads($f, [@names, 'output_type' => 'hoh', 'row_names' => $ask],
			{ 1 => { b => 2 }, 3 => { b => 4 } }, "col_names and row_names, $as");
		reads($f, [@names, filter => { $ask => sub { $_ > 1 } }],
			[ [$name, 'b'], [3, 4] ], "col_names and filter, $as");
		reads(fixture("p,q\n01,02\n"), [@names, colClasses => { $ask => 'integer' }],
			[ [$name, 'b'], [1, '02'] ], "col_names and colClasses, $as");
	}
	reads(fixture("p,q\nx,1,2\n"), ['auto_row_names' => $alpha, 'row_names' => $alpha, 'output_type' => 'hoh'],
		{ x => { p => 1, 'q' => 2 } }, 'auto_row_names and row_names');
	my $x = File::Spec->catfile($dir, 'blank0.xlsx');
	reads($x, ['col_names' => [$bytes, 'b'], 'row_names' => $_, 'output_type' => 'hoh'],
		{ x => { b => 1 }, y => { b => 2 } }, 'an .xlsx, col_names as bytes') for $alpha, $bytes;
	my $v = fixture("##x\n" . join("\t", '#CHROM', qw(POS ID REF ALT QUAL FILTER INFO FORMAT S1))
		. "\n1\t5\t.\tA\tT\t.\t.\t.\tGT\t0/1\n", 'vcf');
	my @cols = (qw(CHROM POS ID REF ALT QUAL FILTER INFO FORMAT), $alpha);
	my ($got) = rd($v, 'col_names' => \@cols, 'row_names' => "$alpha.GT", 'output_type' => 'hoh');
	is_deeply ref $got ? [ keys %$got ] : $got, ['0/1'], 'a VCF, a sample renamed in col_names';
}

# --- a marker past ASCII given as characters
for my $mark ("\x{2116}", "\xE2\x84\x96") {
	my $as = length $mark == 1 ? 'characters' : 'bytes';
	reads(fixture("\xE2\x84\x96$_\n1,2\n"), [comment => $mark], $id, "comment as $as, '$_'")
		for 'id,val', ' id,val';
}

# --- CR CR LF line ends: R and pandas
reads(fixture("a,b\r\r\n\r\r\n1,2\r\r\n#\r\r\n3,4\r\r\n"), $_, $ab, 'CR CR LF')
	for [], [sep => qr/,/], [sep => qr/\s*,\s*/];
reads(fixture("a\r\r\n1\r\r\n\r\r\n3\r\r\n"), [], [ ['a'], [1], [3] ], 'CR CR LF, one column');
reads(fixture(qq{a,b\r\r\n1,"x\r\r\ny"\r\r\n}), [], [ ['a', 'b'], [1, "x\r\r\ny"] ],
	'CR CR LF inside a cell is kept');

# --- refused by name
{
	my $f = fixture("a,b\n1,2\n");
	my ($got) = rd($f, sep => undef);
	like $got, qr/'sep' must be a string or a qr\/\/ regex, not undef/, 'sep => undef';
	($got) = rd($f, 'output_type' => "aoa\n");
	like $got, qr/output_type "aoa\n" isn't allowed/, 'output_type => "aoa\n"';
	($got) = rd(File::Spec->catfile($dir, 'blank0.xlsx'), sep => undef);
	is_deeply $got, [ ['a', 'b'], ['x', 1], ['y', 2] ], 'an .xlsx ignores sep => undef';
}

SKIP: {
	eval { require Test::LeakTrace; 1 } or skip 'Test::LeakTrace not installed', 4;
	my @leak = (
		['comment candidates',   fixture(qq{# by "foo", v2\n# id,val\n#x\n1,2\n})],
		['stray quotes, CR',     fixture(qq{t"\r# 5" x\ra,b\r1,"q"x"y"\r}), skiprows => [0]],
		['an open skipped row',  fixture(qq{"t\na,b\n1,2\n}), skiprows => 1],
		['names from the caller', fixture("p,q\n1,2\n"), 'col_names' => [$alpha, 'b'],
			'row_names' => $alpha, 'output_type' => 'hoh'],
	);
	local $SIG{__WARN__} = sub { };
	for my $c (@leak) {
		my ($name, $f, @opt) = @$c;
		my $run = sub { read_table($f, @opt); return };
		$run->() for 1 .. 3;	# caches and pad allocations
		is Test::LeakTrace::leaked_count($run), 0, "no leak: $name";
	}
}

done_testing;
