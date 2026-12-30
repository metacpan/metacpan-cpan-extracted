#!/usr/bin/env perl
# view()'s edges, found by mutation testing (0.3508).
#
# view(), its frame reader, its renderer and its sizing were cut out of
# LikeR.xs into a small XS file, changed one operator, constant, condition or
# statement at a time, and run against t/view*.t and t/summary*.t. Each block
# here covers a change those files did not notice, or a bug found while reading
# the code for that run; the bugs are marked "up to 0.3507".
#
# There is no reference implementation: the table's format is this module's
# own. The expected values are written out by hand from README.md, or computed
# by perl itself: a HoH's row order is perl's sort. The wide ranges are the
# ones the comment above cp_is_wide() in LikeR.xs names, by their Unicode block
# limits, and the color codes are ECMA-48's 30-37 and the aixterm 90-97.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Test::Exception;
use Test::LeakTrace 'no_leaks_ok';
use Fcntl qw(O_RDWR O_NONBLOCK);
use Hash::Util qw(lock_keys lock_hash);
use Stats::LikeR qw(:all);

$ENV{COLUMNS} = 1000;	# one block of columns, whatever the terminal

sub plain { view($_[0], return_only => 1, color => 0, size => 0, @_[1 .. $#_]) }
sub lines { split /\n/, $_[0] }
# the lines between the first line and its repeat
sub body { my @l = lines(plain(@_)); shift @l; pop @l; @l }
sub first { (lines(plain(@_)))[0] }

# n => 0 shows no rows but still says what the columns are, read off the first
# row. A HoH said "x 0 cols" up to 0.3507, where every other shape had them.
{
	my %d = (
		AoA => [ [ 1, 2 ], [ 3, 4 ] ],                  AoH => [ { x => 1, y => 2 }, { x => 3 } ],
		HoA => { x => [ 1, 3 ], y => [ 2, 4 ] },        HoH => { a => { x => 1, y => 2 }, b => { x => 3 } },
	);
	for my $kind (sort keys %d) {
		is(first($d{$kind}, n => 0), "# $kind: 2 rows x 2 cols\t(showing 0 rows)", "$kind, n => 0: the columns are counted");
	}
	is_deeply([ body($d{HoH}, n => 0) ], [ 'row_name  x  y', '# ... 2 more rows' ], 'HoH, n => 0: and named, with no row');
	is_deeply([ body($d{HoH}, n => 0, cols => [ 'y' ]) ], [ 'row_name  y', '# ... 2 more rows' ], 'HoH, n => 0: cols still chooses');
	is_deeply([ body({ b => { q => 1 }, a => { p => 1 } }, n => 0) ], [ 'row_name  p', '# ... 2 more rows' ],
		'HoH, n => 0: the first row is the first key in order');
	is(first({ a => 1, b => 2 }, n => 0), "# Hash: 1 row x 2 cols\t(showing 0 rows)", 'a flat hash, n => 0');
	is_deeply([ body({ a => 1, b => 2 }, n => 0) ], [ '  a  b', '# ... 1 more row' ], 'a flat hash, n => 0: its row is counted as hidden');
}

# Rows with locked keys. A fetch of a key a restricted hash does not allow
# croaks, so a frame whose locked rows did not all have every column died with
# "Attempt to access disallowed key" up to 0.3507.
{
	my @aoh = ({ a => 1 }, { b => 2 });
	lock_keys(%$_) for @aoh;
	is_deeply([ body(\@aoh) ], [ '       a      b', '0      1  undef', '1  undef      2' ], 'AoH: a locked row without a column shows undef');
	my %hoh = (p => { a => 1 }, q => { b => 1 });
	lock_keys(%{ $_ }) for values %hoh;
	lock_keys(%hoh);
	is_deeply([ body(\%hoh) ], [ 'row_name      a      b', 'p             1  undef', 'q         undef      1' ], 'HoH: likewise');
	my %hoa = (a => [ 1 ]);
	lock_hash(%hoa);
	is_deeply([ body(\%hoa, cols => [ 'a', 'zz' ]) ], [ '   a     zz', '0  1  undef' ], 'a locked HoA: a column it does not have');
	is_deeply([ body(\%hoa, row_names => 'zz') ], [ 'zz     a', 'undef  1' ], 'a locked HoA: row_names it does not have');
	my %flat = (a => 1);
	lock_hash(%flat);
	is_deeply([ body(\%flat, row_names => 'zz') ], [ 'zz     a', 'undef  1' ], 'a locked flat hash: likewise');
	# a key deleted from a locked hash leaves a placeholder, which is no column
	my %gone = (a => 1, b => 2, c => 3);
	lock_keys(%gone);
	delete $gone{b};
	is_deeply([ body([ \%gone ]) ], [ '   a  c', '0  1  3' ], 'a key deleted from a locked row is not a column');
	is_deeply([ body({ r => \%gone }) ], [ 'row_name  a  c', 'r         1  3' ], 'nor from a locked HoH row');
	is_deeply([ body(\%gone) ], [ '   a  c', '0  1  3' ], 'nor from a locked flat hash');
}

# max_width cuts cells and never a column's name, as README.md says. Names
# were cut too up to 0.3507, so that two long ones could read the same.
{
	my $long = 'h' x 100;
	my @l = body([ { "${long}1" => 1, "${long}2" => 2 } ]);
	is($l[0], "   ${long}1  ${long}2", 'names longer than the default max_width are whole');
	@l = body([ { longname => 'longvalue', longlabel => 'labelvalue' } ], max_width => 5, row_names => 'longlabel');
	is($l[0], 'longlabel  longname', "a name is not cut, nor is the label column's");
	is($l[1], 'la...      lo...   ', 'the cell and the label under them are');
	@l = body([ [ 1 ] ], max_width => 1, cols => [ '0' ]);
	is($l[1], '0  1', 'max_width still holds for what follows the header');
	@l = body([ { "a\tb" => 1 } ]);
	is($l[0], '   a\\tb', 'a name is still escaped');
}

# An AoA's columns are whole numbers. nan read column 0, an infinity or 1e30 the
# last column, and 1.5 column 1 under the name "1.5", up to 0.3507.
{
	my $aoa = [ [ 1, 2, 3 ], [ 4, 5 ] ];
	my $inf = 9**9**9;
	for my $c ([ 'nan', $inf - $inf ], [ 'inf', $inf ], [ '-inf', -$inf ], [ '1e30', 1e30 ], [ '-1e30', -1e30 ],
	           [ '2**63', 2**63 ], [ '1.5', 1.5 ], [ "''", '' ], [ '1x', '1x' ]) {
		throws_ok { plain($aoa, cols => [ 0, $c->[1] ]) } qr/view: error: 'cols' must hold column indices for an AoA/, "cols => [$c->[0]] is refused";
	}
	is_deeply([ body($aoa, cols => [ 2, 0 ]) ], [ '       2  0', '0      3  1', '1  undef  4' ], 'columns in the order asked for');
	is_deeply([ body($aoa, cols => [ -1 ]) ], [ '   -1', '0   3', '1   5' ], "a negative one counts from each row's end");
	is_deeply([ body($aoa, cols => [ -3 ]) ], [ '      -3', '0      1', '1  undef' ], 'as far as its first cell and no further');
	is_deeply([ body($aoa, cols => [ 3 ]) ], [ '       3', '0  undef', '1  undef' ], 'one past the end is undef');
	is_deeply([ body($aoa, row_names => 2) ], [ '2      0  1', '3      1  2', 'undef  4  5' ], 'row_names is a column index');
	is_deeply([ body($aoa, row_names => 0) ], [ '0  1      2', '1  2      3', '4  5  undef' ], 'row_names => 0 is a column too');
	is_deeply([ body($aoa, row_names => 1, cols => [ 1, 0 ]) ], [ '1  0', '2  1', '5  4' ], 'and is taken out of cols');
	is_deeply([ body($aoa, row_names => 3) ], [ body($aoa) ], 'one past the last column labels nothing');
	is_deeply([ body([ undef, [ 1 ], 'x', { a => 1 }, [ 1, 2 ] ]) ],
		[ '       0      1', '0  undef  undef', '1      1  undef', '2  undef  undef', '3  undef  undef', '4      1      2' ],
		'what is not an array is a row of undef cells');
	is(first([ undef, undef ]), "# AoH: 2 rows x 0 cols\t(showing 2 rows)", 'no defined row at all: an AoH without columns');
}

# A terminal, for color => 'auto'. The master end of a pseudo-terminal is one;
# where there is none that can be written to, this part is skipped.
#
# macOS calls the master a terminal too, but a write to it sleeps until some
# process opens the other end, which none does here: this file hung there up to
# 0.3510 (perl 5.26.3, OS X 10.9; ptmx_write() in xnu-2422.1.72's
# bsd/kern/tty_ptmx.c). Opened with O_NONBLOCK the write fails instead, so one
# byte is tried first. The flag stays on, so no later write can sleep either.
SKIP: {
	my $pty;
	unless (-c '/dev/ptmx' && sysopen($pty, '/dev/ptmx', O_RDWR | O_NONBLOCK) && -t $pty && syswrite($pty, "\n")) {
		close $pty if $pty && defined fileno $pty;	# here for the reason given at the other close
		skip 'no pseudo-terminal to write to', 7;
	}
	my $d = [ { a => 1 } ];
	my $file = sub {	# what a selected or named handle is given while STDOUT is a terminal
		my @to = @_;
		open my $fh, '>', \my $buf or die "open: $!";
		open my $save, '>&', \*STDOUT or die "dup: $!";
		open STDOUT, '>&', $pty or die "dup: $!";
		my $tty = -t STDOUT;
		my $old = select $fh;
		my $ok = eval { view($d, size => 0, @to ? (to => $fh) : ()); 1 };
		my $err = $@;
		select $old;
		open STDOUT, '>&', $save or die "dup: $!";
		die $err unless $ok;
		close $fh;
		return ($tty, $buf);
	};
	# up to 0.3507 it was STDOUT that was asked, wherever the table went
	my ($tty, $got) = $file->();
	ok($tty, 'STDOUT was a terminal');
	is($got, plain($d), 'a selected file is not painted because STDOUT is a terminal');
	($tty, $got) = $file->('to');
	is($got, plain($d), "nor one given as 'to'");
	my $old = select $pty;
	my $s = eval { view($d, size => 0) };
	select $old;
	is($s, view($d, size => 0, color => 1, return_only => 1), 'a selected terminal is painted, whatever STDOUT is');
	is(view($d, size => 0, to => $pty), $s, "and so is one given as 'to'");
	is(view($d, size => 0, to => $pty, return_only => 0), $s, 'return_only => 0 is no return_only');
	is(view($d, size => 0, to => $pty, color => 0), plain($d), 'unless color => 0');
	# Closed here, because perl warns when an implicit close fails, which is
	# fatal above.  On Haiku closing the terminal gave "Bad file descriptor"
	# (0.3509), after all seven had passed.
	close $pty;
}

# The display width of a character: two columns inside these ranges, one on
# either side of them. The cell is padded to the four columns of 'aaaa'.
{
	my @wide = ([ 0x1100, 0x115F ], [ 0x2E80, 0xA4CF ], [ 0xAC00, 0xD7A3 ], [ 0xF900, 0xFAFF ],
	            [ 0xFE30, 0xFE4F ], [ 0xFF00, 0xFF60 ], [ 0xFFE0, 0xFFE6 ], [ 0x1F300, 0x1FAFF ]);
	for my $r (@wide) {
		for my $c ([ $r->[0] - 1, 1 ], [ $r->[0], 2 ], [ $r->[1], 2 ], [ $r->[1] + 1, 1 ]) {
			my ($cp, $w) = @$c;
			my $bytes = my $ch = chr $cp;
			utf8::encode($bytes);
			my @l = body({ s => [ $ch, 'aaaa' ] });
			is($l[1], "0  $bytes" . ' ' x (4 - $w), sprintf('U+%04X takes %d column%s', $cp, $w, $w == 1 ? '' : 's'));
		}
	}
	# the bits each byte of a character gives: these are told from a wide one by one byte
	for my $c ([ 0xE9, 1 ], [ 0x7FF, 1 ], [ 0x800, 1 ], [ 0x4E2D, 2 ], [ 0x10FFFD, 1 ], [ 0x2F300, 1 ], [ 0x1E300, 1 ]) {
		my ($cp, $w) = @$c;
		my $bytes = my $ch = chr $cp;
		utf8::encode($bytes);
		is((body({ s => [ $bytes, 'aaaa' ] }))[1], "0  $bytes" . ' ' x (4 - $w), sprintf('U+%04X given as UTF-8 bytes', $cp));
	}
}

# Where a cell is cut, and to what.
{
	my $cell = sub { my ($v, @o) = @_; (body({ s => [ $v ] }, @o))[1] };
	is($cell->('x' x 80), '0  ' . 'x' x 80, 'eighty columns fit the default max_width');
	is($cell->('x' x 81), '0  ' . 'x' x 77 . '...', 'eighty-one are cut to it');
	is($cell->('abcde', max_width => 5), '0  abcde', 'a cell of max_width is whole');
	is($cell->('abcdef', max_width => 5), '0  ab...', 'one column more is not');
	is($cell->('x' x 200, max_width => $_), '0  ' . 'x' x 200, "max_width => '$_' cuts nothing") for 0, '';
	is($cell->('abcdef', max_width => 3), '0  ...', 'no room beside the ellipsis: the ellipsis alone');
	is($cell->('abcdef', max_width => 4), '0  a...', 'room for one character');
	is($cell->('abcdef', max_width => 4, ellipsis => ''), '0  abcd', 'an empty ellipsis takes no room');
	my $zh = "\x{4E2D}" x 4;
	my $zb = "\xE4\xB8\xAD";
	is($cell->($zh, max_width => 7), "0  $zb$zb...", 'two wide characters and the ellipsis make seven');
	is($cell->($zh, max_width => 6), "0  $zb...", 'a wide character that would pass the limit is left out');
	is($cell->("$zh", max_width => 8), "0  " . $zb x 4, 'eight columns of wide characters fit in eight');
	is((body({ s => [ $zh, 'abcdefg' ] }, max_width => 6))[1], "0  $zb... ", 'and what was cut is padded by its own width');
	is($cell->("a\0\0bcdef", max_width => 5), "0  a\0...", 'a NUL costs the cut a column');
	is((body({ s => [ "a\0\0bcdef", 'abcde' ] }, max_width => 5))[1], "0  a\0... ", 'though it takes none');
	is($cell->("t\tn\nr\r"), '0  t\\tn\\nr\\r', 'a tab, a newline and a return are each escaped');
	# the two halves of a cut cell end up in one encoding
	my $dots = "\x{2026}";
	is($cell->("\xE9\xFFa\xBF" . 'z' x 9, max_width => 5, ellipsis => $dots), "0  \xC3\xA9\xC3\xBFa\xC2\xBF\xE2\x80\xA6",
		'Latin-1 bytes cut with a character ellipsis: each becomes UTF-8');
	is($cell->('abc' . "\xE9" . 'z' x 9, max_width => 4, ellipsis => $dots), "0  abc\xE2\x80\xA6", 'with none kept, none changes');
	is($cell->("\x{394}" . 'z' x 9, max_width => 3, ellipsis => "\xBB"), "0  \xCE\x94z\xC2\xBB",
		'characters cut with a Latin-1 ellipsis: it becomes UTF-8');
	is($cell->("\xE9" . 'z' x 9, max_width => 3, ellipsis => "\xBB"), "0  \xE9z\xBB", 'bytes and bytes stay bytes');
	is((body([ { a => undef, b => 1 } ], na => 'missing', max_width => 5))[1], '0  mi...  1', "na's text is cut like any other");
}

# Which columns stand together: as many as fit in width, the label column and
# the gaps counted, and always one.
{
	my $d = [ { aaaa => 1, bbbb => 2, cccc => 3 } ];	# each block: 1 + 6 a column
	is_deeply([ body($d, width => 19) ], [ '   aaaa  bbbb  cccc', '0     1     2     3' ], 'nineteen columns fit in nineteen');
	is_deeply([ body($d, width => 18) ], [ '   aaaa  bbbb', '0     1     2', '   cccc', '0     3' ], 'and not in eighteen');
	is_deeply([ body($d, width => 1) ], [ map { ("   $_->[0]", "0     $_->[1]") } [ 'aaaa', 1 ], [ 'bbbb', 2 ], [ 'cccc', 3 ] ],
		'a column a block when none fits');
	is_deeply([ body($d, width => 13, gap => 3) ], [ map { ("    $_->[0]", "0      $_->[1]") } [ 'aaaa', 1 ], [ 'bbbb', 2 ], [ 'cccc', 3 ] ],
		'the gap counts');
	is_deeply([ body([ { l => 'x' x 30, a => 1, b => 2 } ], row_names => 'l', width => 20) ],
		[ 'l' . ' ' x 29 . '  a', 'x' x 30 . '  1', 'l' . ' ' x 29 . '  b', 'x' x 30 . '  2' ], 'a label wider than the width: still one a block');
	local $ENV{COLUMNS} = 18;
	is_deeply([ body($d) ], [ body($d, width => 18) ], 'COLUMNS is the width when none is given');
	is_deeply([ body($d, width => 19) ], [ '   aaaa  bbbb  cccc', '0     1     2     3' ], 'and gives way to one that is');
	my $wide = [ { map { ("column$_" => 1) } 10 .. 25 } ];
	for my $bad ('0', '018', '18x', 'x18', '-18', '', "18\n") {
		$ENV{COLUMNS} = $bad;
		(my $show = $bad) =~ s/\n/\\n/;
		is_deeply([ body($wide) ], [ body($wide, width => 80) ], "COLUMNS '$show' is no width: 80");
	}
	delete $ENV{COLUMNS};
	is_deeply([ body($wide) ], [ body($wide, width => 80) ], 'nor is no COLUMNS');
}

# One or many, in each count the table gives.
{
	my @aoh = map { { a => $_, b => $_ } } 1 .. 4;
	is(first([ { a => 1 } ]), "# AoH: 1 row x 1 col\t(showing 1 row)", 'one of each');
	is(first(\@aoh, n => 1), "# AoH: 4 rows x 2 cols\t(showing 1 row)", 'four rows, one shown');
	is(first(\@aoh, n => 2), "# AoH: 4 rows x 2 cols\t(showing 2 rows)", 'four rows, two shown');
	is((body(\@aoh, n => 3))[-1], '# ... 1 more row', 'one row hidden');
	is((body(\@aoh, n => 2))[-1], '# ... 2 more rows', 'two rows hidden');
	is((body(\@aoh, n => 4))[-1], '3  4  4', 'none hidden: no footer');
	is(first([ map { { a => $_ } } 1 .. 7 ]), "# AoH: 7 rows x 1 col\t(showing 6 rows)", 'six rows by default');
}

# Colors: how one is spelled, and what is painted with which.
{
	my $num = sub { my $l = (split /\n/, view([ [ 7 ] ], return_only => 1, size => 0, color => 1, colors => { number => $_[0] }))[2]; $l =~ /  (.*)\z/ ? $1 : die $l };
	my %code = (black => 30, red => 31, green => 32, yellow => 33, blue => 34, magenta => 35, cyan => 36, white => 37);
	for my $n (sort keys %code) {
		is($num->($n), "\e[$code{$n}m7\e[0m", $n);
		is($num->("bright_$n"), "\e[" . ($code{$n} + 60) . "m7\e[0m", "bright_$n");
	}
	is($num->($_->[0]), "\e[38;2;$_->[1]m7\e[0m", "$_->[0] is a 24-bit color")
		for [ '#000000', '0;0;0' ], [ '#ffffff', '255;255;255' ], [ 'FFFFFF', '255;255;255' ], [ '#09afAF', '9;175;175' ],
		    [ '102030', '16;32;48' ], [ '#9A0bFc', '154;11;252' ];
	is($num->($_), "\e[${_}m7\e[0m", "'$_' is a raw sequence") for '1', '0', '9', '1;31', '38;5;208', '4;';
	is($num->($_), '7', "'$_' is no color") for '', 'Red', 'reds', 'bright', '#12345', '#1234567', '#12345g', '#12345G', '#12345/', '#12345:',
		'#12345@', '#12345`', ';1', '1:2', '1/2', '1;x', '/1', ':1', '#1;31';
	is($num->(undef), '7', 'undef is no color');
	my @l = split /\n/, view([ { a => undef, b => 'x', c => 1, k => 'r' }, { a => 1, b => 'y', c => 2 } ],
		return_only => 1, size => 0, color => 1, row_names => 'k', n => 2,
		colors => { caller_info => '1', hash => '2', array => '3', undef => '4', number => '5', string => '7' });
	my $p = sub { "\e[$_[0]m$_[1]\e[0m" };
	is_deeply(\@l, [ $p->(1, "# AoH: 2 rows x 3 cols\t(showing 2 rows)"),
		join('  ', $p->(2, 'k') . ' ' x 4, ' ' x 4 . $p->(2, 'a'), $p->(2, 'b'), $p->(2, 'c')),
		join('  ', $p->(2, 'r') . ' ' x 4, $p->(4, 'undef'), $p->(7, 'x'), $p->(5, 1)),
		join('  ', $p->(4, 'undef'), ' ' x 4 . $p->(5, 1), $p->(7, 'y'), $p->(5, 2)),
		$p->(1, "# AoH: 2 rows x 3 cols\t(showing 2 rows)") ], 'each kind of text takes its own color, and padding none');
	@l = split /\n/, view([ [ 1 ], [ 2 ] ], return_only => 1, size => 0, color => 1, n => 1, colors => { array => '3', caller_info => '1' });
	like($l[2], qr/\A\e\[3m0\e\[0m  /, 'labels that are all numbers are painted as array');
	is($l[3], $p->(1, '# ... 1 more row'), 'the footer is painted as the first line is');
	is(view([ [ 1 ] ], return_only => 1, size => 0, color => 'auto'), plain([ [ 1 ] ]), "color => 'auto' and return_only: none");
	like(view([ [ 1 ] ], return_only => 1, size => 0, color => 'aut0'), qr/\e\[/, "'aut0' is only a true value");
}

# How a column stands: right when every defined cell is a number, a column of
# nothing but undef included, and the labels likewise, for whom undef is not one.
{
	is_deeply([ body({ long_name => [ undef, undef ], mixed_one => [ 1, 'x' ], numbers_1 => [ 1, undef ] }) ],
		[ '   long_name  mixed_one  numbers_1', '0      undef  1                  1', '1      undef  x              undef' ], 'columns');
	is_deeply([ body([ { k => 1, v => 1 }, { k => 10, v => 1 } ], row_names => 'k') ], [ 'k   v', ' 1  1', '10  1' ], 'labels that are numbers');
	is_deeply([ body([ { k => 1, v => 1 }, { v => 1 } ], row_names => 'k') ], [ 'k      v', '1      1', 'undef  1' ], 'and with an undef among them');
	is_deeply([ body([ { k => 1, v => 1 }, { k => 'ab', v => 1 } ], row_names => 'k') ], [ 'k   v', '1   1', 'ab  1' ], 'or a string');
}

# A HoH's rows in perl's sort order, for keys of every encoding: each pair of
# characters around a boundary between one, two and three bytes, held as
# Latin-1 where it can be, against one another and as prefixes of longer keys.
{
	my @c = ('', 'a', "\x7F", "\x80", "\xBF", "\xC0", "\xE9", "\xFF", "\x{100}", "\x{13F}", "\x{140}", "\x{7FF}", "\x{800}", "\x{FFFD}", "\x{10000}");
	my %seen;
	my @keys = grep { !$seen{$_}++ } map { my $x = $_; map { $x . $_ } @c } @c;
	my %hoh = map { ($_ => { v => 1 }) } @keys;
	my @want = map { my $k = $_; utf8::encode($k) if utf8::is_utf8($k); $k } sort keys %hoh;
	# newer perls give a HoH's Latin-1 key back as bytes, which are printed as they are
	my $rows = sub { my @l = body(\%hoh, @_, na => '-'); shift @l; pop @l if $l[-1] =~ /^# \.\.\. /; map { s/ +1\z//; $_ } @l };
	is_deeply([ $rows->(n => 1000) ], \@want, 'every row: ' . @keys . ' keys in order');
	for my $n (1, 2, 15, 16, 17, 100, @keys - 1) {
		is_deeply([ $rows->(n => $n) ], [ @want[0 .. $n - 1] ], "the first $n of them");
	}
}

# Which rows and columns are read, and what kind of frame it is.
{
	my @late = ((map { [ $_ ] } 1 .. 6), [ 7, 8, 9 ]);
	is(first(\@late), "# AoA: 7 rows x 1 col\t(showing 6 rows)", 'an AoA has the columns of the rows shown');
	is(first(\@late, n => 7), "# AoA: 7 rows x 3 cols\t(showing 7 rows)", 'so one row more can bring more');
	@late = ((map { { a => $_ } } 1 .. 6), { a => 7, b => 8 });
	is(first(\@late), "# AoH: 7 rows x 1 col\t(showing 6 rows)", 'and an AoH');
	is(first(\@late, n => 7), "# AoH: 7 rows x 2 cols\t(showing 7 rows)", 'likewise');
	# a HoA has as many rows as its longest column, wherever that comes in the hash's order
	for my $long ('a' .. 'h') {
		my %hoa = map { ($_ => [ (1) x ($_ eq $long ? 5 : 2) ]) } 'a' .. 'h';
		is(first(\%hoa), "# HoA: 5 rows x 8 cols\t(showing 5 rows)", "a HoA whose longest column is $long");
	}
	# the first defined element decides, and an element that does not exist is not one
	my @holes;
	$holes[2] = { a => 1 };
	is_deeply([ body(\@holes) ], [ '       a', '0  undef', '1  undef', '2      1' ], 'an AoH that starts with holes');
	is(first([ undef, [ 1 ], { a => 1 } ]), "# AoA: 3 rows x 1 col\t(showing 3 rows)", 'an array first: an AoA');
	is(first([ undef, { a => 1 }, [ 1 ] ]), "# AoH: 3 rows x 1 col\t(showing 3 rows)", 'a hash first: an AoH');
	# an n past what a size_t holds is every row, not that number's low bits
	is(first([ [ 1 ], [ 2 ], [ 3 ] ], n => $_), "# AoA: 3 rows x 1 col\t(showing 3 rows)", "n => '$_' is every row")
		for '4294967297', '18446744073709551617', '9' x 40;
	throws_ok { view([ bless([ ], 'HASH') ], return_only => 1) } qr/\ANot a HASH reference/, 'a row blessed into HASH that is an array';
	throws_ok { view([ [ 1 ], bless({ }, 'ARRAY') ], return_only => 1) } qr/\ANot an ARRAY reference/, 'a row blessed into ARRAY that is a hash';
	throws_ok { view({ a => [ 1 ], b => bless({ }, 'ARRAY') }, return_only => 1) } qr/\ANot an ARRAY reference/, 'and a column';
}

# A tied scalar in each place view() reads one: an argument, an option, a color,
# a row, a column.
{
	package Tied;
	sub TIESCALAR { my ($class, $v) = @_; bless \$v, $class }
	sub FETCH { ${ $_[0] } }
	package main;
	tie my $frame, 'Tied', [ { a => 1 }, { a => 2 } ];
	tie my $n, 'Tied', 1;
	tie my $name, 'Tied', 'n';
	is(plain($frame, $name => $n), plain([ { a => 1 }, { a => 2 } ], n => 1), 'a tied frame, option name and option');
	my %color = (number => 0);
	tie $color{number}, 'Tied', 'red';
	like(view([ [ 7 ] ], return_only => 1, color => 1, colors => \%color), qr/\e\[31m7\e\[0m/, 'a tied color');
	{
		require Tie::Hash;
		tie my %colors, 'Tie::StdHash';
		%colors = (number => 'red');
		my %locked = (number => 'red');
		lock_keys(%locked);
		my $want = view([ [ 7 ] ], return_only => 1, color => 1, colors => { number => 'red' });
		is(view([ [ 7 ] ], return_only => 1, color => 1, colors => \%colors), $want, 'a tied hash of colors: its one color, and the defaults');
		is(view([ [ 7 ] ], return_only => 1, color => 1, colors => \%locked), $want, 'and one with locked keys');
		local %ENV = %ENV;
		tie $ENV{COLUMNS}, 'Tied', 9;
		my $d = [ { aaaa => 1, bbbb => 2 } ];
		is_deeply([ body($d) ], [ body($d, width => 9) ], 'a tied COLUMNS');
		untie $ENV{COLUMNS};
	}
	my @aoh = (0, { q => 3 });
	tie $aoh[0], 'Tied', { q => 2 };
	is(plain(\@aoh), plain([ { q => 2 }, { q => 3 } ]), 'a tied row of an AoH');
	my @aoa = (0, [ 3 ]);
	tie $aoa[0], 'Tied', [ 2, 4 ];
	is(plain(\@aoa), plain([ [ 2, 4 ], [ 3 ] ]), 'a tied row of an AoA');
	my %hoa = (x => [ 5 ], y => 0);
	tie $hoa{y}, 'Tied', [ 1, 2 ];
	is(plain(\%hoa), plain({ x => [ 5 ], y => [ 1, 2 ] }), 'a tied column of a HoA');
	%hoa = (y => 0);
	tie $hoa{y}, 'Tied', [ 1, 2 ];
	is(plain(\%hoa), plain({ y => [ 1, 2 ] }), 'which can be the only one');
	my %hoh = (y => 0);
	tie $hoh{y}, 'Tied', { q => 2 };
	is(plain(\%hoh), plain({ y => { q => 2 } }), 'a tied row of a HoH');
}

# Printing: return_only => 0 prints, $| flushes, and summary() prints too.
{
	my $d = [ { a => 1 } ];
	open my $fh, '>', \my $buf or die "open: $!";
	view($d, to => $fh, return_only => 0, size => 0);
	close $fh;
	is($buf, plain($d), 'return_only => 0 prints');
	open $fh, '>', \$buf or die "open: $!";
	my $s = summary([ 1, 2, 3 ], to => $fh);
	close $fh;
	is($buf, $s, 'summary() prints what it returns');
	is($s, summary([ 1, 2, 3 ], return_only => 1), 'the table return_only gives');
	open $fh, '>', \($buf = '') or die "open: $!";
	summary([ 1, 2, 3 ], to => $fh, return_only => 1);
	close $fh;
	is($buf, '', 'and return_only prints nothing');
	# a file on disk: an in-memory handle has nothing to flush
	require File::Temp;
	my ($out, $path) = File::Temp::tempfile(UNLINK => 1);
	view($d, to => $out, size => 0);
	ok(-z $path, 'a short table stays in the buffer of a handle without $|');
	my $old = select $out;
	$| = 1;
	select $old;	# setting $| flushed the first table
	my $before = (-s $path) || 0;
	view($d, to => $out, size => 0);
	cmp_ok(-s $path, '>', $before, 'and is flushed when $| is set');
	close $out;
}

# With no width and no COLUMNS a line is 80 columns.
{
	local $ENV{COLUMNS};
	delete $ENV{COLUMNS};
	is(scalar(body([ { ('a' x 38) => 1, ('b' x 37) => 2 } ])), 2, 'eighty columns are one block');
	is(scalar(body([ { ('a' x 38) => 1, ('b' x 38) => 2 } ])), 4, 'eighty-one are two');
}

# The size walk's record of what it has counted, once it has grown: 60000 rows
# that something else holds as well are spread over megabytes, and its table
# starts with room for one. Sizes are compared with each other, never with a
# number (see t/view.size.t), and are equal on any perl.
{
	my $bytes = \&Stats::LikeR::_view_size;
	my @rows = map { [ $_ ] } 1 .. 60_000;
	my $alone = $bytes->(\@rows);
	my @held = @rows;
	is($bytes->(\@rows), $alone, 'rows another array holds too are each still counted');
	my $y = 1;
	is($bytes->([ \@rows, [ @rows ], \$y ]), $bytes->([ \@rows, [ (\$y) x @rows ], \$y ]), 'and once when the frame holds them twice');
	# a string that is a hash's key, as keys() gives it
	my %h = ('k' x 1000 => 1);
	my $one = $bytes->([ keys %h ]);
	cmp_ok($one, '>=', 1000, "a key's string is counted where it is a cell");
	cmp_ok($bytes->([ (keys %h) x 3 ]) - $one, '<', 3000, 'and not three times over for three cells that share it') if $] >= 5.020;
}

unless ($INC{'Devel/Cover.pm'}) {
	my @locked = ({ a => 1 }, { b => 2 });
	lock_keys(%$_) for @locked;
	my $hoh = { a => { x => 1 }, b => { y => 1 } };
	no_leaks_ok { my $s = plain(\@locked) } 'no leak: locked rows';
	no_leaks_ok { my $s = plain($hoh, n => 0) } 'no leak: a HoH, n => 0';
	no_leaks_ok { eval { plain([ [ 1 ] ], cols => [ 1.5 ]) } } 'no leak: a fractional AoA column';
}

done_testing;
