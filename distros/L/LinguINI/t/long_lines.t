use v5.36;

use Data::Dumper;
use Test::More;
use Time::HiRes qw(time);

use LinguINI;

my $class = 'LinguINI';

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $n = 50_000;
my $lines = 200_000;

# the outcome is the line number of the syntax error, or the data
my @table = (
	[ 'an open bracket and spaces',  '[' . ' ' x $n,                1 ],
	[ 'an open name and spaces',     '[a' . ' ' x $n,               1 ],
	[ 'an open name with spaces',    '[' . 'a ' x $n,               1 ],
	[ 'text far after a header',     '[a]' . ' ' x $n . 'x',        1 ],
	[ 'open brackets',               '[' x $n,                      1 ],
	[ 'a key and spaces',            'a' . ' ' x $n,                1 ],
	[ 'a key with spaces',           'a ' x $n,                     1 ],
	[ 'a gap inside a key',          'a' . ' ' x $n . 'b',          1 ],
	[ 'leading spaces',              ' ' x $n . 'a',                1 ],
	[ 'spaces before a value',       'a=' . ' ' x $n . 'b',         { '.' => { a => 'b' } } ],
	[ 'many semicolons in a value',  'a=' . ' ;x' x $n,             { '.' => { a => ';x' . ' ;x' x ( $n - 1 ) } } ],
	[ 'many comment markers',        'a=' . ' ;' x $n . 'x',        { '.' => { a => '' } } ],
	[ 'semicolons with no =',        'a;' x $n,                     1 ],
	[ 'many newlines',               "\n" x $n . 'a',               $n + 1 ],
	[ 'many quotes',                 'a=' . '"' x $n,                { '.' => { a => '"' x $n } } ],
	[ 'many quotes and spaces',      'a="' . '" ' x $n . 'x',        { '.' => { a => '"' . '" ' x $n . 'x' } } ],
	[ 'many escaped quotes',         'a="' . '\\"' x $n . '"',       { '.' => { a => '"' x $n } } ],
	[ 'escaped quotes, not closed',  'a="' . '\\" ' x $n . 'x',      { '.' => { a => '"' . '\\" ' x $n . 'x' } } ],
	[ 'markers after a quote',       'a="' . ' ;' x $n . 'x',        { '.' => { a => '"' } } ],
	[ 'markers in quotes',           'a="' . 'x ; ' x $n . '"',      { '.' => { a => 'x ; ' x $n } } ],
	[ 'backslashes and markers',     'a="' . 'x \\;' x $n . '" z',   { '.' => { a => '"' . 'x \\;' x $n . '" z' } } ],
	[ 'a quote after many keys',     "k = v ; c\n" x $lines . qq(b="c ; d"\n), { '.' => { k => 'v', b => 'c ; d' } } ],
	# the line number shows that it read all of the lines before the error
	[ 'many blank lines',            " \n" x $lines . 'a',          $lines + 1 ],
	[ 'many comments',               "; c\n" x $lines . 'a',        $lines + 1 ],
	[ 'many headers',                "[a long name]\n" x $lines . 'a', $lines + 1 ],
	[ 'many headers with comments',  "[a long name] ; c\n" x $lines . 'a', $lines + 1 ],
	[ 'many continued values',       "k = a \\\n  b\n" x $lines . 'a', 2 * $lines + 1 ],
	[ 'one value on many lines',     "k = a \\\n" . "  b \\\n" x $lines . "c\na", $lines + 3 ],
	[ 'headers, comments, and blank lines', "[s]\n; c\n\n" x $lines . 'a', 3 * $lines + 1 ],
	[ 'many keys',                   "k = v\n" x $lines . 'a',      $lines + 1 ],
	);

my @decoded;

sub dumped ( $data ) {
	local $Data::Dumper::Sortkeys = 1;
	local $Data::Dumper::Terse    = 1;
	local $Data::Dumper::Useqq    = 1;
	return Dumper( $data );
	}

# the same texts after a wide character, which makes perl keep them as UTF-8
# and count positions in them differently
foreach my $row ( @table ) {
	my( $label, $text, $outcome ) = @$row;
	$outcome++ unless ref $outcome;
	push @decoded, [ "decoded: $label", "; \x{263A}\n$text", $outcome ];
	}

# and with long runs of wide characters
push @decoded,
	[ 'decoded: a long key',      "\x{263A}" x $n,              1 ],
	[ 'decoded: a long name',     '[' . "\x{E9} " x $n,         1 ],
	[ 'decoded: a long value',    "a=" . "\x{263A} " x $n,      { '.' => { a => join ' ', ( "\x{263A}" ) x $n } } ],
	[ 'decoded: many long lines', "k\x{E9} = \x{263A}\n" x $lines . "\x{E9}", $lines + 1 ];

foreach my $row ( @table, @decoded ) {
	my( $label, $text, $outcome ) = @$row;
	my $expected = ref $outcome ? dumped( $outcome ) : "Syntax error at line $outcome of the string";

	subtest $label => sub {
		my $start  = time;
		my $config = eval { $class->read_string( $text ) };
		my $error  = $@;
		cmp_ok time - $start, '<', 2, 'parsing finishes quickly';

		my $got = $config ? dumped( $config->as_hash )
			: $error =~ /\A(Syntax error at line \d+ of the string)/ ? $1
			: $error;

		# don't use is(), which would print the whole long line
		unless( $got eq $expected ) {
			fail 'parsing has the right outcome';
			diag 'got: ', substr( $got, 0, 100 );
			return;
			}

		pass 'parsing has the right outcome';
		};
	}

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
