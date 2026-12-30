#!/usr/bin/env perl

# write_table's LaTeX output escapes '$' wherever it writes the caller's data:
# cells, headers and row labels.
#
# Up to 0.3509 '$' was left alone, for cells that hold math.  A cell with one
# '$', such as a price, stopped pdflatex with "Missing $ inserted".
#
# Provenance.  The cases marked pandas are from pandas 3.0.4,
# tests/io/formats/test_to_latex.py, class TestToLatexEscape, whose expected
# cells are frozen here:
#   test_to_latex_escape_special_chars              a column of & % $ # _ { } ~ ^ \
#   test_to_latex_escape_special_chars_in_index_names   the same in a header
#   df_with_symbols                                 the header co$e^x$
# to_latex(escape=True) writes each '$' as \$ and so does write_table.  The two
# differ on purpose for { } ~ ^ and \, which pandas escapes and write_table
# keeps, so that a cell can hold LaTeX of its own.
#
# R 4.6 has no LaTeX table writer in its base packages.

require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp;
use Test::More;
use Test::LeakTrace 'no_leaks_ok';
use Stats::LikeR qw(write_table);

my $dir = File::Temp->newdir;
my $seq = 0;

# The lines of the file write_table makes of $data, without the first, the
# provenance comment, which names this script.
sub lines_of {
	my ($ext, $data, @opt) = @_;
	my $file = "$dir/t" . ++$seq . ".$ext";
	write_table($data, $file, 'quiet' => 1, @opt);
	open my $fh, '<', $file or die "cannot read $file: $!";
	my @line = <$fh>;
	close $fh;
	chomp @line;
	shift @line if $ext eq 'tex';
	return @line;
}

# What one cell becomes, as the only cell of its row and not bold.
sub cell {
	my ($text, @opt) = @_;
	my @line = lines_of('tex', [['h'], [$text]], 'tex_bold_1st_col' => 0, 'row_names' => 0, @opt);
	(my $got = $line[2]) =~ s/\\\\\z//;
	return $got;
}

# ---- pandas: every LaTeX special, one per row ---------------------------
{
	my @case = (    # [cell, write_table, whether pandas writes the same]
		['&',  '\&', 1], ['%', '\%', 1], ['$', '\$', 1], ['#', '\#', 1], ['_', '\_', 1],
		['{',  '{',  0], ['}', '}',  0], ['~', '~',  0], ['^', '^',  0], ['\\', '\\', 0],
	);
	for my $c (@case) {
		my ($in, $want, $same) = @$c;
		is cell($in), $want, "pandas, special characters: $in " . ($same ? 'as pandas writes it' : 'is kept, unlike pandas');
	}
	my @line = lines_of('tex', [['&%$#_{}}~^'], [1]], 'row_names' => 0);
	is $line[1], '\textbf{\&\%\$\#\_{}}~^} \\\\ \hline', 'pandas, special characters in a header';
	@line = lines_of('tex', { 'co$e^x$' => ['a', 'b'], 'co^l1' => ['a', 'b'] }, 'col_names' => ['co$e^x$', 'co^l1']);
	is $line[1], '\textbf{co\$e^x\$} & \textbf{co^l1} \\\\ \hline', 'pandas, df_with_symbols: the header co$e^x$';
}

# ---- every printable ASCII character ------------------------------------
# The whole of the documented escaping, so that a character added to it or
# lost from it fails here.
{
	my %escaped = (
		'#' => '\#', '_' => '\_', '%' => '\%', '&' => '\&', '$' => '\$',
		'<' => '\textless{}', '>' => '\textgreater{}',
	);
	my (@got, @want);
	for my $ord (0x21 .. 0x7e) {
		my $c = chr $ord;
		push @got,  cell("a${c}b");
		push @want, 'a' . (exists $escaped{$c} ? $escaped{$c} : $c) . 'b';
	}
	is_deeply \@got, \@want, 'exactly # _ % & $ < > are escaped, of all printable ASCII';
}

# ---- where the '$' stands in the cell -----------------------------------
is cell('$5'),           '\$5',             'one $ at the start';
is cell('5$'),           '5\$',             'one $ at the end';
is cell('US$5'),         'US\$5',           'one $ in the middle';
is cell('$5 to $10'),    '\$5 to \$10',     'two, which TeX would read as math';
is cell('$$'),           '\$\$',            'two together, which TeX would read as display math';
is cell('$x_1$'),        '\$x\_1\$',        '$ beside another escaped character';
is cell('$p^2$'),        '\$p^2\$',         'math written with $ prints its dollar signs';
is cell('\(p^2\)'),      '\(p^2\)',         'math written \(...\) is kept';
is cell("\$5\0\$6"),     "\\\$5\0\\\$6",    'a $ after a NUL';

# ---- a '$' that the cell has already escaped ----------------------------
# An odd number of backslashes before it escapes the '$'; an even number is
# that many halves of \\, a line break, and leaves it bare.
is cell('\$5'),          '\$5',             '\$ is not escaped again';
is cell('\\\\$5'),       '\\\\\$5',         '\\\\$: a line break, then a $ to escape';
is cell('\\\\\\$5'),     '\\\\\\$5',        '\\\\\\$: a line break, then a $ already escaped';
is cell('\\\\\\\\$5'),   '\\\\\\\\\$5',     'four backslashes, then a $ to escape';
is cell('\$5 or $6'),    '\$5 or \$6',      'one $ escaped by the cell and one not';
is cell('\$$'),          '\$\$',            'the $ after a \$ is escaped';
is cell('\textit{a}$5'), '\textit{a}\$5',   'a backslash further back does not count';

# ---- a cell held as UTF-8 takes another path ----------------------------
is cell(chr(0x0394) . '$5'),   '\textDelta{}\$5',  'UTF-8: a $ after a Greek letter';
is cell('\$5' . chr(0x0394)),  '\$5\textDelta{}',  'UTF-8: \$ is not escaped again';
is cell('\\' . chr(0x0394) . '$'), '\\\textDelta{}\$', 'UTF-8: a backslash before another character does not count';
is cell(chr(0x20ac) . '5, $6'), "\xe2\x82\xac5, \\\$6", 'UTF-8: a $ after a character that is kept';
is cell("\xe95 \$6"), "\xc3\xa95 \\\$6", 'a Latin-1 byte before a $';

# ---- every place the caller's data is written ---------------------------
{
	my $row = '\textbf{\$a} & \$b\\\\';    # the first column is bold
	my $head = '\textbf{x\$} & \textbf{y\$} \\\\ \hline';
	my %frame = (
		'AoA' => [['x$', 'y$'], ['$a', '$b']],
		'AoH' => [{ 'x$' => '$a', 'y$' => '$b' }],
		'HoA' => { 'x$' => ['$a'], 'y$' => ['$b'] },
	);
	for my $shape (sort keys %frame) {
		my @opt = $shape eq 'AoA' ? () : ('col_names' => ['x$', 'y$']);
		my @line = lines_of('tex', $frame{$shape}, @opt);
		is_deeply [@line[1, 2]], [$head, $row], "$shape: headers and cells, bold and not";
	}
	my @line = lines_of('tex', { '$a' => { 'y$' => '$b' } }, 'row_names' => 'x$');
	is_deeply [@line[1, 2]], [$head, $row], 'HoH: the row label and the name of its column';

	@line = lines_of('tex', [['a', 'b'], ['x', undef]], 'undef_val' => '$NA');
	is $line[2], '\textbf{x} & \$NA\\\\', 'undef_val';
	@line = lines_of('tex', [['a', 'b'], ['$5', 12345.678]], 'tex_format' => 1);
	is $line[2], '\textbf{\$5} & 1.235e+04\\\\', 'tex_format => 1: a price is text and is escaped';

	@line = lines_of('tex', $frame{AoA}, 'tex_longtable_head' => '(continued, $n$ rows)');
	is scalar(grep { $_ eq $head } @line), 2, 'tex_longtable_head: both copies of the header';
	is scalar(grep { $_ eq $row } @line), 1, 'tex_longtable_head: the row';
	is scalar(grep { $_ eq '\caption[]{(continued, $n$ rows)}\\\\' } @line), 1, 'tex_longtable_head: the caption is LaTeX and is kept';
}

# ---- what is not escaped ------------------------------------------------
is cell('\includesvg{a$b.svg}'), '\includesvg{a$b.svg}', 'an \includesvg cell is kept';
{
	my @line = lines_of('tex', [['a'], [1]], 'tex_comment' => 'costs $5');
	is $line[0], '% costs $5', 'a tex_comment is kept';
	is_deeply [lines_of('csv', [['x$'], ['$5']], 'row_names' => 0)], ['x$', '$5'], 'a .csv is not escaped';
}

no_leaks_ok {
	eval { write_table([['x$'], ['$5'], ['\$6'], [chr(0x0394) . '$']], "$dir/leak.tex", 'quiet' => 1) };
} 'no leaks: escaping $' unless $INC{'Devel/Cover.pm'};

done_testing();
