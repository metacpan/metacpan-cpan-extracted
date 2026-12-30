#!/usr/bin/env perl
# write_table: the bugs its second mutation analysis found in 0.3509, fixed in
# 0.3510: the caller's pragmas and variables reaching the file, tied data that
# changes during the call, LaTeX cells that TeX misreads, names and separators
# held as bytes, and the label column of an empty table.
#
# Provenance. Each case marked with a program was run in it on 2026-12-27 and
# its result frozen here:
#   pandas 3.0.4 (Python 3.14.4)
#     DataFrame(columns=['gene','n']).set_index('gene').to_csv() is "gene,n\n";
#     DataFrame({'a': [1.5], 'b': [2]}).to_csv(index=False) is "a,b\n1.5,2\n" with
#     locale.setlocale(LC_ALL, 'de_DE.UTF-8') in force;
#     DataFrame({'n': [12345.678, 2.0]}, index=[10090, 10091]).to_latex(
#     float_format='%.4g') labels its rows 10090 and 10091 beside 1.235e+04 and 2.
#   R 4.6.2, xtable 1.8-8
#     print(xtable(d, digits = 4, display = c("s", "g"))) of the same numbers
#     under row names "10090" and "10091" prints both names whole.
#   Python 3.14.4 csv.writer(delimiter='\xa7')
#     writes the row ['\xe9', 2] as C3 A9 C2 A7 32 in UTF-8.
#   openpyxl 3.1.5
#     load_workbook() of the workbooks below gives the sheet names and the
#     comment the tests ask for.
#   pdfTeX 1.40.28 (TeX Live 2025)
#     typesets both LaTeX tables below with every cell in place. The tables
#     0.3509 wrote for the same data stopped it with "Missing number, treated as
#     zero" and "Paragraph ended before \text@command was complete".
# The rest (tied data, objects as file names, perl's own variables) has no
# counterpart in R or Python, and tests what write_table's documentation says.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use File::Temp ();
use File::Spec ();
use POSIX ();
use Stats::LikeR qw(read_table write_table);

{
	package Tied::Cell;	# a scalar whose FETCH runs a sub first
	sub TIESCALAR { my ($class, $value, $sub) = @_; return bless [$value, $sub], $class }
	sub FETCH { my $self = shift; $self->[1]->(); return $self->[0] }
}
{
	package Tied::Names;	# an array that counts its FETCHes
	our $fetched = 0;
	sub TIEARRAY  { my ($class, @names) = @_; return bless [@names], $class }
	sub FETCHSIZE { return scalar @{ $_[0] } }
	sub FETCH     { $fetched++; return $_[0][ $_[1] ] }
}
{
	package Named::File;	# as Path::Tiny does: an array that stringifies to a path
	use overload '""' => sub { $_[0][0] }, fallback => 1;
	sub new { my ($class, $path) = @_; return bless [$path], $class }
}

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $seq = 0;

sub path { return File::Spec->catfile($dir, 'f' . $seq++ . ".$_[0]") }

sub slurp {
	my ($file) = @_;
	open my $fh, '<', $file or return "cannot open $file: $!";
	binmode $fh;
	local $/;
	my $bytes = <$fh>;
	close $fh;
	return $bytes;
}

# a text file with its row ends as "\n" (CR LF on Windows) and, for LaTeX, without
# the first line, which names this script
sub text {
	my ($file) = @_;
	my $text = slurp($file);
	$text =~ s/\r\n/\n/g;
	$text =~ s/\A%written by [^\n]*\n//;
	return $text;
}

# write_table() to a new file of that extension; its text
sub written {
	my ($ext, $data, @opt) = @_;
	my $f = path($ext);
	write_table($data, $f, 'quiet' => 1, @opt);
	return text($f);
}

# ---- the calling code's pragmas and variables ----

# characters past ASCII and past Latin-1, a quoted line break, a number, and more
# than one 8 KB buffer of rows
my @wide = (['a', "\x{e9}\x{3b1}"], ["\xe9", 2], [1.5, "q\nr"], map { [$_, "row $_"] } 1 .. 2000);
my %plain;
for my $ext (qw(csv csv.gz csv.bz2 xlsx tex)) {
	my $f = path($ext);
	write_table(\@wide, $f, 'quiet' => 1);
	$plain{$ext} = slurp($f);
	is_deeply(read_table($f, 'output_type' => 'aoa')->[2], [1.5, "q\nr"], "$ext: the plain file reads back")
		unless $ext eq 'tex';
}

sub same_file {
	my ($name, $write) = @_;
	for my $ext (sort keys %plain) {
		my $f = path($ext);
		my @w;
		local $SIG{__WARN__} = sub { push @w, @_ };
		$write->($f);
		ok slurp($f) eq $plain{$ext}, "$name: .$ext holds the same bytes";
		is_deeply \@w, [], "$name: .$ext: no warning";
	}
	return;
}

{
	use open ':encoding(UTF-8)';
	same_file('use open :encoding(UTF-8)', sub { write_table(\@wide, $_[0], 'quiet' => 1) });
}
{
	use open ':encoding(iso-8859-1)';
	same_file('use open :encoding(iso-8859-1)', sub { write_table(\@wide, $_[0], 'quiet' => 1) });
}
{
	use open ':utf8';
	same_file('use open :utf8', sub { write_table(\@wide, $_[0], 'quiet' => 1) });
}
{
	use bytes;
	same_file('use bytes', sub { write_table(\@wide, $_[0], 'quiet' => 1) });
}
same_file('$\ and $,', sub {
	local $\ = "\n";
	local $, = '-';
	write_table(\@wide, $_[0], 'quiet' => 1);
});

# in place, through a symlink, where no temporary file is made
SKIP: {
	my ($target, $link) = (path('xlsx'), path('xlsx'));
	skip 'no symlinks here', 1 unless eval { symlink $target, $link };
	use open ':encoding(UTF-8)';
	write_table(\@wide, $link, 'quiet' => 1);
	ok slurp($target) eq $plain{xlsx}, 'use open :encoding(UTF-8): an .xlsx written in place';
}

SKIP: {
	my $was = POSIX::setlocale(POSIX::LC_NUMERIC());
	my $comma;
	for my $name (qw(de_DE.UTF-8 de_DE.utf8 de_DE fr_FR.UTF-8 fr_FR.utf8 fr_FR es_ES.UTF-8 it_IT.UTF-8
			nl_NL.UTF-8 pl_PL.UTF-8 pt_BR.UTF-8 ru_RU.UTF-8 de_DE.ISO8859-1 German_Germany.1252)) {
		next unless POSIX::setlocale(POSIX::LC_NUMERIC(), $name);
		$comma = $name;
		last if (POSIX::localeconv()->{'decimal_point'} // '') eq ',';
		undef $comma;
	}
	unless (defined $comma) {
		POSIX::setlocale(POSIX::LC_NUMERIC(), $was);
		skip 'no locale with a decimal comma here', 6;
	}
	my (%got, $before, $after, $outside);
	{
		use locale;
		my ($x, $y) = (2.5, 2.5);
		$before = "$x";
		$got{$_} = path($_) for qw(csv xlsx tex);
		write_table([{ 'a' => 1.5, 'b' => 2 }], $got{$_}, 'quiet' => 1, 'tex_format' => 1) for sort keys %got;
		$after = "$y";
	}
	$outside = written('csv', [{ 'a' => 1.5, 'b' => 2 }]);
	POSIX::setlocale(POSIX::LC_NUMERIC(), $was);
	is text($got{csv}), "a,b\n1.5,2\n", "use locale, $comma: a number in a .csv has a point (pandas)";
	like slurp($got{xlsx}), qr/<c r="A2"><v>1\.5<\/v><\/c>/, "use locale, $comma: ... and is a number cell in an .xlsx";
	like text($got{tex}), qr/^\\textbf\{1\.5\} & 2\\\\$/m, "use locale, $comma: ... and has a point in LaTeX";
	is $outside, "a,b\n1.5,2\n", "$comma without use locale: a point too";
	is $before, '2,5', "$comma: the calling code's own numbers have a comma";
	is $after, $before, "$comma: ... and still do after the call";
}

# ---- data and options that a FETCH changes ----

# Each of these ended perl 5.44 with a segmentation fault in 0.3509. What the call
# makes of such data matters less than that it returns, or dies saying so.
sub survives {
	my ($name, $data) = @_;
	my $f = path('xlsx');
	my $ok = eval { write_table($data, $f, 'quiet' => 1); 1 };
	ok $ok || $@ =~ /\Awrite_table: /, $name or diag $@;
	return;
}
{
	my %book = ('A' => [undef, undef, [1]], 'B' => [['a'], [1]]);
	tie $book{A}[0], 'Tied::Cell', undef, sub {
		$book{A} = [['x'], [1]];
		my @reused = map { [1 .. 50] } 1 .. 200;
	};
	survives('a cell whose FETCH replaces the array that holds it', \%book);
}
for my $all (0, 1) {
	my %book = ('A' => 1, 'B' => [['a'], [1]]);
	my $n = 0;
	tie $book{A}, 'Tied::Cell', [['a'], [2]], sub {
		return if ++$n != 2;
		if ($all) { %book = () } else { delete $book{B} }
	};
	my $f = path('xlsx');
	ok !eval { write_table(\%book, $f, 'quiet' => 1); 1 }, 'a sheet deleted by the FETCH of another is refused: '
		. ($all ? 'all of them' : 'one');
	like $@, qr/^write_table: sheet 'B': the data frame changed while it was being written$/, '... and named';
	ok !-e $f, '... and no file is made';
}
for my $case (
	['sep',                ';;;',        "7;;;\n"],
	['undef_val',          'NA' x 40,    '7,' . 'NA' x 40 . "\n"],
	['tex_col_align',      'l',          "\\begin{tabular}{|l|l|} \\hline\n"],
	['tex_size',           '\small' x 5, '\small' x 5 . "\n"],
	['tex_longtable_head', 'cap' x 10,   '\caption[]{' . 'cap' x 10 . "}\\\\\n"],
) {
	my ($opt, $value, $want) = @$case;
	my $t = [['a', 'b'], [1, undef]];
	for my $cell ($t->[0][0], $t->[1][0]) {
		tie $cell, 'Tied::Cell', 7, sub {
			undef $value;
			my @reused = map { 'Z' x (10 + $_) } 1 .. 200;
			$value = 'Q' x 5000;
		};
	}
	my $got = written($opt =~ /^tex/ ? 'tex' : 'csv', $t, $opt => $value);
	ok index($got, $want) >= 0, "$opt is the value it had at the call, though a FETCH changes the variable"
		or diag $got;
}

# ---- the label column ----

for my $shape ([], {}) {
	my $as = ref $shape;
	is written('csv', $shape, 'col_names' => ['gene', 'n'], 'row_names' => 'gene'), "gene,n\n",
		"empty $as: a row_names that is also in col_names is written once (pandas)";
	is written('csv', $shape, 'col_names' => ['gene', 'n'], 'row_names' => 'id'), "id,gene,n\n",
		"empty $as: another name is a column of its own";
	is written('csv', $shape, 'col_names' => ['gene', 'n'], 'row_names' => 1), ",gene,n\n",
		"empty $as: row_names => 1";
	is written('csv', $shape, 'col_names' => ['gene', 'n'], 'row_names' => 0), "gene,n\n",
		"empty $as: row_names => 0";
}
is written('csv', [{ 'gene' => 'TP53', 'n' => 3 }], 'col_names' => ['gene', 'n'], 'row_names' => 'gene'),
	"gene,n\nTP53,3\n", 'the same header with a row';

for my $case (
	['a hash of hashes', { 'x' => { 'k' => 1, 'v' => 2 } }],
	['an array of arrays', [[1, 2]]],
	['a flat hash', { 'k' => 1, 'v' => 2 }],
) {
	my ($shape, $data) = @$case;
	tie my @names, 'Tied::Names', 'k', 'v';
	my $f = path('csv');
	ok !eval { write_table($data, $f, 'quiet' => 1, 'row_names' => 'k', 'col_names' => \@names); 1 },
		"$shape: row_names that is a tied col_names is refused";
	like $@, qr/^write_table: row_names 'k' collides with an existing column$/, "$shape: ... saying why";
	$Tied::Names::fetched = 0;
	is written('csv', $data, 'row_names' => 0, 'col_names' => \@names), "k,v\n1,2\n",
		"$shape: a tied col_names";
	is $Tied::Names::fetched, 2, "$shape: ... each name FETCHed once";
}

# ---- LaTeX ----

my @taxa = ("\\textbf{taxid} & \\textbf{n} \\\\ \\hline\n", "\\textbf{10090} & 1.235e+04\\\\\n", "\\textbf{10091} & 2\\\\\n");
is written('tex', { 10090 => { 'n' => 12345.678 }, 10091 => { 'n' => 2 } }, 'row_names' => 'taxid', 'tex_format' => 1),
	"\\begin{tabular}{|c|c|} \\hline\n$taxa[0]$taxa[1]$taxa[2]\\hline \\end{tabular}\n",
	'tex_format leaves the keys of a hash of hashes whole (pandas, xtable)';
for my $case (
	['a hash of arrays', { 'taxid' => [10090, 10091], 'n' => [12345.678, 2] }],
	['an array of hashes', [{ 'taxid' => 10090, 'n' => 12345.678 }, { 'taxid' => 10091, 'n' => 2 }]],
) {
	my ($shape, $data) = @$case;
	is written('tex', $data, 'row_names' => 'taxid', 'tex_format' => 1),
		"\\begin{tabular}{|c|c|} \\hline\n$taxa[0]$taxa[1]$taxa[2]\\hline \\end{tabular}\n",
		"tex_format leaves the labels of $shape whole";
}
like written('tex', [['taxid', 'n'], [10090, 12345.678]], 'tex_format' => 1), qr/^\\textbf\{1\.009e\+04\} & 1\.235e\+04\\\\$/m,
	'... and formats a first column that is data';
like written('tex', [['n'], map { [12345.678] } 1 .. 10000], 'tex_format' => 1, 'row_names' => 'row'),
	qr/^\\textbf\{9999\} & 1\.235e\+04\\\\\n\\textbf\{10000\} & 1\.235e\+04\\\\$/m, '... and leaves row numbers whole';

is written('tex', [["a\n\nb", 'c'], [1, 2], ['[0.1, 0.5]', 3], [' *x', 3], ['x[1]', '[2]'], ["p\n\nq", 1]], 'tex_bold_1st_col' => 0),
	"\\begin{tabular}{|c|c|} \\hline\n\\textbf{a\nb} & \\textbf{c} \\\\ \\hline\n1 & 2\\\\\n{}[0.1, 0.5] & 3\\\\\n"
	. "{} *x & 3\\\\\nx[1] & [2]\\\\\np\n\nq & 1\\\\\n\\hline \\end{tabular}\n",
	'a first cell that \\\\ would take for its argument gets {} (pdfTeX)';
is written('tex', [['a'], ['[1]'], ['*']]),
	"\\begin{tabular}{|c|} \\hline\n\\textbf{a} \\\\ \\hline\n\\textbf{[1]}\\\\\n\\textbf{*}\\\\\n\\hline \\end{tabular}\n",
	'... and needs none in \textbf';
like written('tex', { '[a]' => { 'n' => 1 } }, 'tex_bold_1st_col' => 0, 'row_names' => 'id'), qr/^\{\}\[a\] & 1\\\\$/m, '... a row label too';
like written('tex', [['a'], ['[1]']], 'tex_bold_1st_col' => 0, 'tex_longtable' => 1), qr/^\{\}\[1\]\\\\$/m, '... in a longtable too';

for my $case (    # a cell, and what \textbf{} is given
	["p\n\nq",         "p\nq",   'a blank line'],
	["p\n \t\n\n  q",  "p\n  q", 'several, with blanks on them'],
	["p\r\rq",         "p\nq",   'two CRs'],
	["p\r\n\r\nq",     "p\nq",   'two CR LFs'],
	["p\fq",           "p\nq",   'a form feed'],
	["\n\np\n\n",      "\np\n",  'blank lines at both ends'],
	["p\nq",           "p\nq",   'one line end, which stays'],
	["p\n  q \n",      "p\n  q \n", 'single line ends, which stay'],
) {
	my ($cell, $want, $name) = @$case;
	my $f = path('tex');
	write_table([[$cell], [$cell]], $f, 'quiet' => 1);
	my $n = () = text($f) =~ /\\textbf\{\Q$want\E\}/g;
	is $n, 2, "a bold cell and a header with $name (pdfTeX)" or diag text($f);
}
{
	my $f = path('tex');
	write_table([["p\rq"], ["p\r\nq"]], $f, 'quiet' => 1);
	my $raw = slurp($f);
	ok index($raw, "\\textbf{p\rq}") > 0, 'a single CR in a bold cell stays';
}

# ---- text held as bytes ----

my $section = "\xa7";
utf8::upgrade(my $section_chars = $section);
for my $case (['Latin-1 bytes', $section], ['characters', $section_chars], ['UTF-8 bytes', "\xc2\xa7"]) {
	my ($held, $sep) = @$case;
	for my $ext (qw(csv csv.gz)) {
		my $f = path($ext);
		write_table([['a', 'b'], ["\xe9", 2], ["x\xa7y", 3]], $f, 'quiet' => 1, 'sep' => $sep);
		is text($f), "a\xc2\xa7b\n\xc3\xa9\xc2\xa72\n\"x\xc2\xa7y\"\xc2\xa73\n",
			"sep as $held is written as UTF-8 (Python csv)" if $ext eq 'csv';
		is_deeply read_table($f, 'output_type' => 'aoa', 'sep' => $sep), [['a', 'b'], ["\xc3\xa9", 2], ["x\xc2\xa7y", 3]],
			".$ext, sep as $held: read_table reads it back with the same sep";
	}
}
{
	my $f = path('csv');
	open my $fh, '>', $f or die "$f: $!";
	binmode $fh;
	print {$fh} "a\xa7b\n\xe9\xa71\n";
	close $fh or die "$f: $!";
	is_deeply read_table($f, 'output_type' => 'aoa', 'sep' => $section), [['a', 'b'], ["\xe9", 1]],
		'a Latin-1 file is still cut at the byte A7';
}

{
	my $f = path('xlsx');
	write_table([['a'], [1]], $f, 'quiet' => 1, 'xlsx_sheet' => "Donn\xc3\xa9es",
		'xlsx_comment' => ["caf\xc3\xa9", "na\xefve", "\x{3b1}"]);
	my $raw = slurp($f);    # its parts are stored, not compressed
	ok index($raw, "<sheet name=\"Donn\xc3\xa9es\"") > 0, 'xlsx_sheet as UTF-8 bytes (openpyxl)';
	ok index($raw, "\ncaf\xc3\xa9\nna\xc3\xafve\n\xce\xb1</dc:description>") > 0, 'xlsx_comment as bytes and as characters (openpyxl)';
	$f = path('xlsx');
	write_table([['a'], [1]], $f, 'quiet' => 1, 'xlsx_comment' => "caf\xc3\xa9");
	ok index(slurp($f), "\ncaf\xc3\xa9</dc:description>") > 0, 'xlsx_comment as one string';

	$f = path('xlsx');
	write_table({ "Donn\xc3\xa9es" => [['a'], [1]], "\xe9" => [['b'], [2]], "\x{3b1}" => [['c'], [3]] }, $f, 'quiet' => 1);
	is_deeply read_table($f, 'output_type' => 'aoa'), { "Donn\xe9es" => [['a'], [1]], "\xe9" => [['b'], [2]], "\x{3b1}" => [['c'], [3]] },
		'the keys of a workbook as UTF-8 bytes, Latin-1 bytes and characters (openpyxl)';
	ok !eval { write_table({ "\xc3\xa9" => [['a'], [1]], "\xe9" => [['b'], [2]] }, path('xlsx'), 'quiet' => 1); 1 },
		'two keys that name the same sheet are refused';
	like $@, qr/^write_table: worksheet names .* are the same with case ignored/, '... saying so';
}

# ---- a separator that starts with # ----

for my $sep ('#', '#|') {
	my @rows = (['', 5], [1, 2], ['', ''], [' ', 1], ['#x', 1]);
	my $f = path('csv');
	write_table([['a', 'b'], @rows], $f, 'quiet' => 1, 'sep' => $sep);
	is text($f), join('', map { "$_\n" } "a${sep}b", "\"\"${sep}5", "1${sep}2", "\"\"${sep}", " ${sep}1", "\"#x\"${sep}1"),
		"sep '$sep': an empty first field is quoted";
	my $n = @{ read_table($f, 'output_type' => 'aoa', 'sep' => $sep) };
	is $n, 1 + @rows, "sep '$sep': ... and read_table skips no row";
}

# ---- an object as the file name ----

{
	my $temp = File::Temp->new('SUFFIX' => '.csv', 'DIR' => $dir);
	write_table([{ 'a' => 1 }], $temp, 'quiet' => 1);
	is text("$temp"), "a\n1\n", 'a File::Temp object as the second argument';
	my $path = path('csv');
	write_table([{ 'a' => 2 }], Named::File->new($path), 'quiet' => 1);
	is text($path), "a\n2\n", 'an object that overloads ""';
	write_table('data' => [{ 'a' => 3 }], 'file' => Named::File->new($path), 'quiet' => 1);
	is text($path), "a\n3\n", '... given as file';
	ok !eval { write_table([{ 'a' => 1 }], \my $x, 'quiet' => 1); 1 }, 'a plain reference is no file name';
	like $@, qr/unknown argument/, '... and refused as before';
}

# ---- leaks ----

my $object = Named::File->new(path('csv'));
my %book   = ("Donn\xc3\xa9es" => [['a'], [1]], "\xe9" => [['b'], [2]]);
my ($csv, $xlsx, $tex) = map { path($_) } qw(csv xlsx tex);
my @names = ('k', 'v');
write_table([['a'], [1]], $xlsx, 'quiet' => 1);    # loads what a first workbook loads
no_leaks_ok { write_table([[1, 2]], $object, 'quiet' => 1, 'sep' => $section, 'col_names' => \@names) } 'no leak: .csv';
no_leaks_ok { write_table([], $csv, 'quiet' => 1, 'row_names' => 'k', 'col_names' => \@names) } 'no leak: an empty table';
no_leaks_ok { write_table(\%book, $xlsx, 'quiet' => 1, 'xlsx_comment' => ["caf\xc3\xa9", "\xe9"]) } 'no leak: .xlsx';
no_leaks_ok { write_table([["a\n\nb"], ['[1]']], $tex, 'quiet' => 1, 'tex_bold_1st_col' => 0) } 'no leak: .tex';
no_leaks_ok {
	eval { write_table({ 'x' => { 'k' => 1 } }, $csv, 'quiet' => 1, 'row_names' => 'k', 'col_names' => \@names) };
} 'no leak: a call that is refused';
no_leaks_ok {
	eval { write_table({ 'A' => [[1]], 'B' => [1] }, $xlsx, 'quiet' => 1) };
} 'no leak: a workbook that is refused';

done_testing();
