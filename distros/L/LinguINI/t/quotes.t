use v5.36;

use Test::More;

use File::Temp qw(tempdir);

use LinguINI;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI';

sub output_of ( $config ) {
	my $output = '';
	open my $fh, '>', \$output or die "Could not open a string: $!";
	$config->write( $fh );
	close $fh or die "Could not close a string: $!";
	return $output;
	}

# the value of k in each line
my @read = (
	[ 'a word',                       'k="a"',                       'a' ],
	[ 'spaces around the quotes',     "k = \t \"a\" \t",             'a' ],
	[ 'nothing',                      'k=""',                        '' ],
	[ 'spaces at the ends',           "k=\" a\t\"",                  " a\t" ],
	[ 'only spaces',                  'k="  "',                      '  ' ],
	[ 'comment markers',              'k="a ; b # c"',               'a ; b # c' ],
	[ 'a marker at the end',          'k="a ;"',                     'a ;' ],
	[ 'a comment after them',         'k="a" ; b',                   'a' ],
	[ 'a marker, then a comment',     'k="a ; b" # c',               'a ; b' ],
	[ 'a comment with quotes',        'k="a" ; say "b"',             'a' ],
	[ 'escaped quotes',               'k="a \\"b\\" c"',             'a "b" c' ],
	[ 'only an escaped quote',        'k="\\""',                     '"' ],
	[ 'escaped quotes and a marker',  'k="a \\" ; b"',               'a " ; b' ],
	[ 'no interpolation',             'k="C:\\new\\t"',              'C:\\new\\t' ],
	[ 'two backslashes',              'k="a\\\\b"',                  'a\\\\b' ],
	[ 'two backslashes and a quote',  'k="a\\\\"b"',                 'a\\"b' ],
	[ 'a backslash at the end',       'k="C:\\dir\\"',               'C:\\dir\\' ],
	[ 'a backslash and a comment',    'k="C:\\dir\\" ; c',           'C:\\dir\\' ],
	[ 'a backslash by a marker',      'k="a \\; b ;\\ c"',           'a \\; b ;\\ c' ],
	[ 'single quotes inside',         q(k="'a'"),                    q('a') ],

	[ 'one quote',                    'k="',                         '"' ],
	[ 'no closing quote',             'k="a',                        '"a' ],
	[ 'no closing quote, a comment',  'k="a ; b',                    '"a' ],
	[ 'text after them',              'k="a" b',                     '"a" b' ],
	[ 'text before them',             'k=a "b"',                     'a "b"' ],
	[ 'two strings',                  'k="C:\\a.exe" "%1"',          '"C:\\a.exe" "%1"' ],
	[ 'a quote with no backslash',    'k="a "b" c"',                 '"a "b" c"' ],
	[ 'doubled quotes',               'k=""a""',                     '""a""' ],
	[ 'a comment with no space',      'k="a";b',                     '"a";b' ],
	[ 'a later =',                    'k=a="b ; c"',                 'a="b' ],
	[ 'single quotes',                q(k='a ; b'),                  q('a) ],
	[ 'escapes with no quotes',       'k=\\"a\\"',                   '\\"a\\"' ],
	);

subtest 'reading' => sub {
	foreach my $row ( @read ) {
		my( $label, $line, $value ) = @$row;
		# a line after it, and other lines that have comments and quotes
		foreach my $text ( $line, "$line\nz=1\n", qq(a="1 ; 2"\n$line\nz=1 ; "2"\n) ) {
			my $config = $class->read_string( $text );
			is $config->global( 'k' ), $value, $label;
			is $config->global( 'z' ), 1, "$label: the next line" if $text =~ /z/;
			}
		}
	};

subtest 'only a value can be in quotes' => sub {
	is_deeply $class->read_string( qq("a"=1\n["s"]\n"b" = "2"\n) )->as_hash,
		{ '.' => { '"a"' => 1 }, '"s"' => { '"b"' => 2 } }, 'a key and a section name keep them';
	is_deeply $class->read_string( qq(; a="b ; c"\n[s] ; a="b ; c"\n[t] ;a="b ; c"\n[u="] ; "\n) )->as_hash,
		{ s => {}, t => {}, 'u="' => {} }, 'comments and headers';

	foreach my $row (
		[ 'a comment in a key',   'a ; b="c ; d"',   'a' ],
		[ 'a comment in a name',  '[a="b ; c"]',     '[a="b' ],
		[ 'no key',               '="a ; b"',        '="a ; b"' ],
		[ 'more than one line',   qq(a="b\nc ; d"),  'c' ],
		) {
		my( $label, $text, $quoted ) = @$row;
		ok ! eval { $class->read_string( $text ); 1 }, "$label: it dies";
		like $@, qr/\ASyntax error at line \d of the string: '\Q$quoted\E' at /, "$label: the message";
		}
	};

# how each value is written
my @write = (
	[ 'a',              'k=a' ],
	[ '',               'k=' ],
	[ 'a b',            'k=a b' ],
	[ 'a  b',           'k=a  b' ],
	[ 'a=b',            'k=a=b' ],
	[ '#fff',           'k=#fff' ],
	[ '; a',            'k=; a' ],
	[ 'a;b',            'k=a;b' ],
	[ 'a ;b',           'k=a ;b' ],
	[ 'a; b',           'k=a; b' ],
	[ 'a "b"',          'k=a "b"' ],
	[ '"a',             'k="a' ],
	[ '"',              'k="' ],
	[ '"a" "b"',        'k="a" "b"' ],
	[ 'C:\\new',        'k=C:\\new' ],
	[ '\\"a\\"',        'k=\\"a\\"' ],
	[ "a\xA0",          "k=a\xA0" ],

	[ ' ',              'k=" "' ],
	[ ' a',             'k=" a"' ],
	[ "a\t",            "k=\"a\t\"" ],
	[ 'a ; b',          'k="a ; b"' ],
	[ "a\t#\tb",        "k=\"a\t#\tb\"" ],
	[ 'a ;',            'k="a ;"' ],
	[ '; a ; b',        'k="; a ; b"' ],
	[ '"a"',            'k="\\"a\\""' ],
	[ '""',             'k="\\"\\""' ],
	[ '"a\\" b"',       'k="\\"a\\\\" b\\""' ],
	[ 'a " ; b',        'k="a \\" ; b"' ],
	[ ' C:\\dir\\',     'k=" C:\\dir\\"' ],
	[ 'C:\\dir\\',      'k="C:\\dir\\"' ],
	[ '\\',             'k="\\"' ],
	[ ' a\\"',          'k=" a\\\\""' ],
	);

subtest 'writing' => sub {
	foreach my $row ( @write ) {
		my( $value, $line ) = @$row;
		my $label = $value =~ s/([^ -~])/sprintf '\\x{%X}', ord $1/ger;
		my $config = $class->read_string( '' );

		is $config->set( '.', 'k', $value ), 1, "set takes [$label]";
		my $output = output_of( $config );
		utf8::decode( $output );
		is $output, "$line\n", "the line for [$label]";
		is $class->read_string( $output )->global( 'k' ), $value, "[$label] reads back the same";
		is $config->global( 'k' ), $value, "[$label] is still in the object";
		}
	};

subtest 'names that work' => sub {
	foreach my $name ( 'a b', 'a;b', 'a ;b', 'a ;', 'a#', '"a"', '"a ;b"', "\xE9", 'a[]' ) {
		my $config = $class->read_string( '' );
		$config->set( $name, $name, 1 ) unless $name =~ /\]/;
		$config->set( 's', $name, 2 );
		my $output = output_of( $config );
		utf8::decode( $output );
		is_deeply $class->read_string( $output )->as_hash, $config->as_hash, $name =~ s/([^ -~])/?/gr;
		}
	};

# what can't be written
my $dir = tempdir( CLEANUP => 1 );

sub refused ( $label, $message, $section, $key, $value ) {
	my $path = "$dir/refused.ini";
	open my $fh, '>', $path or die "Could not open '$path': $!";
	print {$fh} "old=1\n";
	close $fh or die "Could not close '$path': $!";

	my $config = $class->read_string( "[server]\nport=80\n" );
	$config->set( $section, $key, $value );

	my $line = __LINE__ + 1;
	ok ! eval { $config->write( $path ); 1 }, "$label: write dies";
	like $@, qr/\ACould not write \Q$message\E at \Q$0\E line $line\.$/, "$label: the message";

	open $fh, '<', $path or die "Could not open '$path': $!";
	is join( '', readline $fh ), "old=1\n", "$label: the file is the same";
	return;
	}

subtest 'what write refuses' => sub {
	foreach my $bad ( "a\nb", "a\n", "\n", "a\rb", "a\r", "1\n[x]\ny=2" ) {
		my $label = $bad =~ s/([^ -~])/sprintf '\\x{%X}', ord $1/ger;
		refused( "the value [$label]", "'port' in section 'server': the value has a line ending",
			'server', 'port', $bad );
		refused( "the global value [$label]", "'port': the value has a line ending", '.', 'port', $bad );
		}

	foreach my $bad ( '', "a\nb", "a\n", "a\rb", ' a', 'a ', "a\t", '=', 'a=b', ';a', '#a', '[a', "a ; b" ) {
		my $label = $bad =~ s/([^ -~])/sprintf '\\x{%X}', ord $1/ger;
		refused( "the key [$label]", "'$bad' in section 'server': the key would not read back the same",
			'server', $bad, 1 );
		}

	foreach my $bad ( '', "a\nb", "a\n", "a\rb", ' a', 'a ', 'a]', 'a]b', 'a ; b', "a]\n[b" ) {
		my $label = $bad =~ s/([^ -~])/sprintf '\\x{%X}', ord $1/ger;
		refused( "the section [$label]", "section '$bad': the name would not read back the same", $bad, 'k', 1 );
		}

	refused( 'no value', "'port' in section 'server': it has no value", 'server', 'port', undef );
	refused( 'a reference', "'port' in section 'server': the value is a reference", 'server', 'port', [] );
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
