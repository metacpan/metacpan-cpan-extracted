use v5.36;

use Test::More;

use Errno qw(ENOENT);
use File::Temp qw(tempdir);
use Time::HiRes qw(time);

use LinguINI;
use LinguINI::Lint;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI::Lint';
my $dir   = tempdir( CLEANUP => 1 );

sub make_file ( $name, $content ) {
	my $path = "$dir/$name";
	open my $fh, '>', $path or die "Could not create '$path': $!";
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Could not close '$path': $!";
	return $path;
	}

sub error ( $type, $line, %rest ) {
	return { type => $type, level => 'error', line => $line, %rest };
	}

sub warning ( $type, $line, %rest ) {
	return { type => $type, level => 'warning', line => $line, %rest };
	}

sub carriage ( $line, %rest ) {
	return error( 'carriage-return', $line, %rest );
	}

sub syntax ( $line, $text ) {
	return error( 'syntax', $line, text => $text );
	}

# a warning about the value of the global key k
sub about_value ( $type, $value ) {
	return warning( $type, 1, section => '.', key => 'k', value => $value );
	}

my @table = (
	[ 'no text',                 '',                                  [] ],
	[ 'blank lines',             "\n \t\n\n",                         [] ],
	[ 'a good file',             "a=1\n; c\n[s] # c\nb = 2 ; c\n",    [] ],
	[ 'no last line ending',     "[s]\na=1",                          [] ],
	[ 'CRLF line endings',       "a=1\r\nb=2\r\n",                    [ carriage( 1 ) ] ],
	[ 'CR line endings',         "a=1\rb=2\r",                        [ carriage( 1 ) ] ],
	[ 'only a carriage return',  "\r",                                [ carriage( 1 ) ] ],
	[ 'a later one',             "a=1\n\n; c\r\n",                    [ carriage( 3 ) ] ],
	[ 'a byte order mark',       "\x{FEFF}[s]\n",                     [] ],

	[ 'a NUL character',         "a=1\nb=\0\n",                       [ warning( 'nul', 2 ) ] ],
	[ 'a bad line',              "a=1\nport: 80\n",                   [ syntax( 2, 'port: 80' ) ] ],

	[ 'a continued value',       "a=1 \\\n  2 \\\n  3\nb=4\n",        [] ],
	[ 'after a continued value', "a=1 \\\n  2\nb\n",                  [ syntax( 3, 'b' ) ] ],
	[ 'a continued bad line',    "a=1\nb \\\n  c\n",                  [ syntax( 2, 'b c' ) ] ],
	[ 'a \\ in a comment',       "; c \\\nb\n",                       [ syntax( 2, 'b' ) ] ],
	[ 'a \\ in quotes',          qq(a="C:\\dir\\"\nb\n),              [ syntax( 2, 'b' ) ] ],
	[ 'a NUL in a second line',  "a=1\\\n\0\n",                       [ warning( 'nul', 2 ) ] ],
	[ 'a continued one',         "a=1\\\r\n2\r\nb\r\n",               [ carriage( 1 ), syntax( 3, 'b' ) ] ],
	[ 'one in a second line',    "a=1\n[s]\na=\0\\\n2\r\n",
		[ warning( 'nul', 3 ), carriage( 4 ) ] ],
	[ 'a continued repeat',      "a=1\\\n2\na=3\\\n4\n",
		[ warning( 'repeated-key', 3, section => '.', key => 'a', first => 1 ) ] ],
	[ 'a key in a value',        "[s]\ndir=C:\\dir\\\nport = 80\nb=2\n",
		[ warning( 'key-in-value', 3, section => 's', key => 'dir', other => 'port' ) ] ],
	[ 'two keys in a value',     "a=1\\\nb=2\\\n  c=3\\\nd=4\n",
		[ map warning( 'key-in-value', $_->[0], section => '.', key => 'a', other => $_->[1] ), [ 2, 'b' ], [ 4, 'd' ] ] ],
	[ 'an indented = in a value', "a=1 \\\n  b=2\n",                   [] ],
	[ 'a = in a quoted value',   qq(a="1 \\\nb=2"\n),                 [] ],
	[ 'a continued key',         "a \\\nb=2\n",                       [] ],
	[ 'the line is as written',  "  abc ; c\n",                       [ syntax( 1, '  abc ; c' ) ] ],
	[ 'a mark on a bad line',    "\x{FEFF}abc\n",                     [ syntax( 1, "\x{FEFF}abc" ) ] ],
	[ 'every bad line',          "a\nb=1\n[\r\n=2",
		[ syntax( 1, 'a' ), carriage( 3 ), syntax( 3, '[' ), syntax( 4, '=2' ) ] ],

	[ 'a repeated global key',   "a=1\na=2\n",
		[ warning( 'repeated-key', 2, section => '.', key => 'a', first => 1 ) ] ],
	[ 'a key three times',       "[s]\na=1\na=2\na=3\n",
		[ map warning( 'repeated-key', $_, section => 's', key => 'a', first => 2 ), 3, 4 ] ],
	[ 'a key in two sections',   "a=0\n[s]\na=1\n[t]\na=2\n",         [] ],
	[ 'a repeated section',      "[s]\n[t]\n[s]\n",
		[ warning( 'repeated-section', 3, section => 's', first => 1 ) ] ],
	[ 'a key in a repeated section', "[s]\na=1\n[s]\na=2\n",
		[
		warning( 'repeated-section', 3, section => 's', first => 1 ),
		warning( 'repeated-key', 4, section => 's', key => 'a', first => 2 ),
		] ],

	[ 'keys that differ in case', "[s]\nPort=1\nport=2\nPORT=3\nport=4\n",
		[
		warning( 'key-case', 3, section => 's', key => 'port', other => 'Port', first => 2 ),
		warning( 'key-case', 4, section => 's', key => 'PORT', other => 'Port', first => 2 ),
		warning( 'repeated-key', 5, section => 's', key => 'port', first => 3 ),
		] ],
	[ 'case folding',            "Stra\xDFe=1\nSTRASSE=2\n",
		[ warning( 'key-case', 2, section => '.', key => 'STRASSE', other => "Stra\xDFe", first => 1 ) ] ],
	[ 'case in two sections',    "[s]\na=1\n[t]\nA=2\n",              [] ],
	[ 'sections that differ in case', "[Server]\n[server]\n[SERVER]\n[server]\n",
		[
		warning( 'section-case', 2, section => 'server', other => 'Server', first => 1 ),
		warning( 'section-case', 3, section => 'SERVER', other => 'Server', first => 1 ),
		warning( 'repeated-section', 4, section => 'server', first => 2 ),
		] ],

	[ 'double quotes',           qq(k = "Bob"\n),                     [] ],
	[ 'single quotes',           "k='Bob'",                           [ about_value( 'quoted-value', "'Bob'" ) ] ],
	[ 'empty quotes',            'k=""',                              [] ],
	[ 'two strings',             qq(k="a" "b"\n),                     [ about_value( 'quoted-value', '"a" "b"' ) ] ],
	[ 'a comment in quotes',     qq(k="a ;b"\n),                      [] ],
	[ 'one quote',               qq(k="\n),                           [] ],
	[ 'quotes that differ',      qq(k="a'\n),                         [] ],
	[ 'a quote at one end',      qq(k="a" b\n),                       [] ],

	( map
		[ "a comment in '$_'", "k=$_\n", [ about_value( 'comment-in-value', $_ ) ] ],
		'80 ;note', '80; note', '80 #note', "80\t#note", "80#\tnote", '#fff ;note', 'a;; b' ),
	( map
		[ "no comment in '$_'", "k=$_\n", [] ],
		'#fff', 'http://h/#top', 'a;b', 'a#', '; x', ';x', '##' ),

	[ 'a space at the end of a value', "k=1\xA0\n",                   [ about_value( 'odd-space', "1\xA0" ) ] ],
	[ 'a space at the start of a value', "k=\x{3000}1\n",             [ about_value( 'odd-space', "\x{3000}1" ) ] ],
	[ 'a form feed',             "k=1\f\n",                           [ about_value( 'odd-space', "1\f" ) ] ],
	[ 'a zero width space in a key', "\x{200B}k=1\n",
		[ warning( 'odd-space', 1, section => '.', key => "\x{200B}k" ) ] ],
	[ 'a later byte order mark', "\n\x{FEFF}k=1\n",
		[ warning( 'odd-space', 2, section => '.', key => "\x{FEFF}k" ) ] ],
	[ 'an odd key and value',    "k\x{85}=\x{FEFF}\n",
		[
		warning( 'odd-space', 1, section => '.', key => "k\x{85}" ),
		warning( 'odd-space', 1, section => '.', key => "k\x{85}", value => "\x{FEFF}" ),
		] ],
	[ 'an odd section name',     "[s\xA0]\n",
		[ warning( 'odd-space', 1, section => "s\xA0" ) ] ],
	[ 'odd spaces inside',       "[a\xA0b]\na\xA0b=c\x{200B}d\n",     [] ],

	[ 'the order in one line',   "[s]\nk=a;b\r\nk='a ;b'\r\n",
		[
		carriage( 2 ),
		warning( 'repeated-key', 3, section => 's', key => 'k', first => 2 ),
		warning( 'quoted-value', 3, section => 's', key => 'k', value => "'a ;b'" ),
		warning( 'comment-in-value', 3, section => 's', key => 'k', value => "'a ;b'" ),
		] ],
	[ 'a section and its ending', "[s]\n[S]\r\n",
		[
		carriage( 2 ),
		warning( 'section-case', 2, section => 'S', other => 's', first => 1 ),
		] ],
	[ 'only the errors on a bad line', "a=1\nabc\0\n",                [ syntax( 2, "abc\0" ) ] ],

	[ 'after a bad header',      qq([s]\na=1\n [bad\na='q'\na=2\nA=3\n[s]\na=4\n),
		[
		syntax( 3, ' [bad' ),
		warning( 'quoted-value', 4, key => 'a', value => "'q'" ),
		warning( 'repeated-section', 7, section => 's', first => 1 ),
		warning( 'repeated-key', 8, section => 's', key => 'a', first => 2 ),
		] ],
	[ 'a header with a NUL',     "a=1\n[s\0]\na=2\n",                 [ warning( 'nul', 2 ) ] ],
	[ 'after another bad line',  "a=1\nabc\na=2\n",
		[ syntax( 2, 'abc' ), warning( 'repeated-key', 3, section => '.', key => 'a', first => 1 ) ] ],

	[ 'accented and wide text',  "[caf\xE9]\n\x{263A}=\x{1F600}\n\x{263A}=2\n",
		[ warning( 'repeated-key', 3, section => "caf\xE9", key => "\x{263A}", first => 2 ) ] ],
	[ 'a surrogate',             "\x{D800}=\x{110000}\n\x{D800}=2\n",
		[ warning( 'repeated-key', 2, section => '.', key => "\x{D800}", first => 1 ) ] ],
	);

foreach my $row ( @table ) {
	my( $label, $text, $expected ) = @$row;

	subtest $label => sub {
		is_deeply $class->check_string( $text ), $expected, 'the problems are right';
		};
	}

subtest 'a file' => sub {
	my $path = make_file( 'a.ini', "\xEF\xBB\xBFcaf\xC3\xA9=1\r\ncaf\xC3\xA9=2\r\n" );
	is_deeply $class->check_file( $path ),
		[ carriage( 1, file => $path ),
			warning( 'repeated-key', 2, section => '.', key => "caf\xE9", first => 1, file => $path ) ],
		'the strings are decoded, and the path is there';

	is_deeply $class->check_file( make_file( 'good.ini', "a=1\n" ) ), [], 'a good file has none';
	is_deeply $class->check_file( make_file( 'empty.ini', '' ) ), [], 'an empty file has none';
	};

subtest 'bytes that aren\'t UTF-8' => sub {
	my $path = make_file( 'bad.ini', "a=1\n; \xE9\nabc\xC3\n\xFF\0\n" );
	is_deeply $class->check_file( $path ),
		[ map +{ %$_, file => $path },
			error( 'not-utf8', 2 ), error( 'not-utf8', 3 ), error( 'not-utf8', 4 ) ],
		'each line is reported';

	$path = make_file( 'header.ini', "a=1\n[\xE9]\na=2\n" );
	is_deeply $class->check_file( $path ), [ error( 'not-utf8', 2, file => $path ) ],
		'the section is unknown after a header';

	$path = make_file( 'mark.ini', "\xEF\xBB\xBF[\xE9]\na=1\na=2\n" );
	is_deeply $class->check_file( $path ), [ error( 'not-utf8', 1, file => $path ) ],
		'and after one with a byte order mark';
	};

subtest 'errors point at the caller' => sub {
	my $missing = "$dir/missing.ini";
	my @rows = (
		[ 'a missing file', sub { $class->check_file( $missing ) },
			do { local $! = ENOENT; qr/\ACould not open '\Q$missing\E': \Q$!\E/ } ],
		[ 'a directory',    sub { $class->check_file( $dir ) },    qr/\ACould not (?:open|read) '\Q$dir\E': .+/ ],
		[ 'no file name',   sub { $class->check_file() },          qr/\ANo file name/ ],
		[ 'an empty name',  sub { $class->check_file( '' ) },      qr/\ANo file name/ ],
		[ 'no text',        sub { $class->check_string( undef ) }, qr/\ANo text to parse/ ],
		);

	foreach my $row ( @rows ) {
		my( $label, $code, $message ) = @$row;
		ok ! eval { $code->(); 1 }, "it dies for $label";
		like $@, qr/$message at \Q$0\E line \d+\.$/, "the message for $label";
		}
	};

subtest 'the caller\'s things stay the same' => sub {
	my $path  = make_file( 'leave.ini', "abc\n\xC3\xA9=1\r\n" );
	my $text  = "\x{FEFF}abc\na=1\r\n";
	my $copy  = $text;
	my @died;
	local $SIG{__DIE__} = sub { push @died, @_ };

	foreach my $row (
		[ 'check_file',   sub { $class->check_file( $path ) } ],
		[ 'check_string', sub { $class->check_string( $text ) } ],
		) {
		my( $label, $code ) = @$row;
		local $/ = 'x';
		local $_ = 'y';
		$@ = 'z';
		$! = ENOENT;
		my $problems = $code->();
		my @got = ( $! + 0, $@, $/, $_ );

		is_deeply \@got, [ ENOENT, 'z', 'x', 'y' ], "\$!, \$\@, \$/, and \$_ after $label";
		is $problems->[0]{type}, 'syntax', "$label found the bad line";
		}

	is $text, $copy, 'the string is unchanged';
	is_deeply \@died, [], 'the __DIE__ handler is not called';
	};

# LinguINI refuses a file exactly when there's an error
sub agrees ( $text ) {
	my $path = make_file( 'agree.ini', $text );
	my $read = eval { LinguINI->read_file( $path ); 1 };
	my $errors = grep $_->{level} eq 'error', $class->check_file( $path )->@*;
	return !! $read != !! $errors;
	}

sub agrees_about_string ( $text ) {
	my $read = eval { LinguINI->read_string( $text ); 1 };
	my $errors = grep $_->{level} eq 'error', $class->check_string( $text )->@*;
	return !! $read != !! $errors;
	}

subtest 'agrees with the parser about the syntax and error tests' => sub {
	my @texts = (
		"a=1\n[s]\nb=2\n", "[s]\nb=2\n", "a=1\n[_]\na=2\n", "  [ s t ] \t\n\t a b \t=  c d \t\n",
		"a=1\xA0\n", "a=\nb = \n", "[0]\n0=0\n", "a=b=c\n", "; x=1\n  # y=2 ; z\na=1\n",
		"[s] ; c\n[t];c\n[u] # c\n", "a=1 ; c\nb=2\t#\tc\nc=3 ;\nd = ; c\n",
		"a = #fff\nb=http://h/#f\nc=x;y\nd=1 ;c\ne=; x\n", qq(a="x\\n"\n), "a[]=1\n", "a=1\na=2\n",
		"[s]\na=1\n[t]\n[s]\nb=2\n", "[s]\na=1\nA=2\n[S]\n", "[s]\r\na=1\nb=2\r\r\nc=3",
		"\x{FEFF}a=\x{263A}\n", "\xEF\xBB\xBFa=1\n", "[.a]\n[a.]\n[..]\n", '', "\n \t\n\n",
		"a=1 ; c\r\n", "a=x\xA0",

		"[s]\n\nabc\n", "a=1\n =1\n", "[]\n", "[ ]\n", "a=1\n; c\n[s\nb=1\n", "[s] x\n", "[s]=1\n",
		"[a]b]\n", "[.]\n", "a=1\n[ . ]\n", "[.] ; c\n", "key ; b=1\n", "a=1\r\n\r\nabc\r\n",
		"\xFF\xFEa\0=\0001\0", "\xFE\xFF\0a\0=\0001", "a\0=\0001\0", "\0a\0=\0001", "a=b\0c",
		"\xFF\xFE=1\n",
		);

	foreach my $i ( 0 .. $#texts ) {
		ok agrees_about_string( $texts[$i] ), "string $i";

		my $bytes = $texts[$i];
		utf8::encode( $bytes );
		ok agrees( $bytes ), "file $i";
		ok agrees( $texts[$i] ), "the characters of $i as bytes" unless $texts[$i] =~ /[^\x00-\xFF]/;
		}
	};

subtest 'agrees with the parser about random texts' => sub {
	my @pieces = (
		'a', 'A', 'b', ' ', "\t", '=', '=', ';', '#', '[', ']', '.', '"', "\n", "\n", "\n", "\r", "\r\n",
		"k=v\n", "[s]\n", ' ; ', "\xC3\xA9", "\xEF\xBB\xBF", "\xC2\xA0", "\0", "\xE9", "\xC3",
		);
	srand 1;

	my @differ;
	my $refused = 0;
	foreach ( 1 .. 5_000 ) {
		my $text = join '', map $pieces[ rand @pieces ], 1 .. rand 12;
		push @differ, $text unless agrees( $text );
		my $decoded = $text;
		push @differ, $text if utf8::decode( $decoded ) and ! agrees_about_string( $decoded );
		$refused++ unless eval { LinguINI->read_file( "$dir/agree.ini" ); 1 };
		}

	is_deeply \@differ, [], 'no text differs';
	ok $refused > 500 && $refused < 4_500, 'many texts are good, and many are not';
	};

# the limit is far above what this takes, for slow and busy machines
subtest 'speed with many bad lines in a string' => sub {
	my $n = 200_000;
	my $text = "a bad line\n" x $n;
	my $start = time;
	my $problems = $class->check_string( $text );
	cmp_ok time - $start, '<', 10, 'it finishes quickly';
	is scalar @$problems, $n, 'the number of problems';
	};

subtest 'speed' => sub {
	my $n = 100_000;
	my @rows = (
		[ 'many keys',            "k = v\n" x $n,                                   $n - 1 ],
		[ 'many warnings',        "[s]\r\n" . "Key = 'a ;b'\n" x $n,                3 * $n ],
		[ 'many bad lines',       "a bad line\n" x $n,                              $n ],
		);

	foreach my $row ( @rows ) {
		my( $label, $text, $count ) = @$row;
		my $path = make_file( 'big.ini', $text );
		my $start = time;
		my $problems = $class->check_file( $path );
		cmp_ok time - $start, '<', 5, "$label finishes quickly";
		is scalar @$problems, $count, "$label: the number of problems";
		}

	my $long = 100_000;
	foreach my $row (
		[ 'spaces in a value',       'k=a' . ' ' x $long . 'b' ],
		[ 'markers in a value',      'k=a' . ' ;x' x $long ],
		[ 'markers with no space',   'k=' . ';#' x $long ],
		[ 'quotes in a value',       'k="' . '"a' x $long ],
		[ 'odd spaces in a value',   'k=a' . "\x{A0}" x $long . 'b' ],
		[ 'odd spaces in a name',    '[a' . "\x{200B}" x $long . 'b]' ],
		[ 'a long wide key',         "\x{263A}" x $long . '=1' ],
		[ 'a long bad line',         '[' . ' a' x $long ],
		) {
		my( $label, $text ) = @$row;
		my $start = time;
		$class->check_string( $text );
		cmp_ok time - $start, '<', 2, "$label finishes quickly";
		}
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
