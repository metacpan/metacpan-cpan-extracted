use v5.36;

use Test::More;

use File::Temp qw(tempfile);

use LinguINI;

my $class = 'LinguINI';

my @table = (
	# label                       text                         line  quoted
	[ 'a key with no =',          "[s]\n\nabc\n",              3,    'abc' ],
	[ 'no key',                   "a=1\n =1\n",                2,    ' =1' ],
	[ 'an empty header',          "[]\n",                      1,    '[]' ],
	[ 'a blank header',           "[ ]\n",                     1,    '[ ]' ],
	[ 'an unclosed header',       "a=1\n; c\n[s\nb=1\n",       3,    '[s' ],
	[ 'text after a header',      "[s] x\n",                   1,    '[s] x' ],
	[ 'a header with a value',    "[s]=1\n",                   1,    '[s]=1' ],
	[ 'a bracket in a header',    "[a]b]\n",                   1,    '[a]b]' ],
	[ 'the global key',           "[.]\n",                     1,    '[.]' ],
	[ 'a padded global key',      "a=1\n[ . ]\n",              2,    '[ . ]' ],
	[ 'a commented global key',   "[.] ; c\n",                 1,    '[.]' ],
	[ 'a comment hiding the =',   "key ; b=1\n",               1,    'key' ],
	[ 'after a continued line',   "a=1 \\\n 2 \\\n 3\nabc\n",  4,    'abc' ],
	[ 'a continued bad line',     "a=1\nb \\\n  c\n",          2,    'b c' ],
	[ 'after a \\ in a comment',  "a=1 \\\n2\n; c \\\nabc\n",  4,    'abc' ],
	[ 'a continued header',       "[s] \\\na=1\n",             1,    '[s] a=1' ],
	);

foreach my $row ( @table ) {
	my( $label, $text, $line, $quoted ) = @$row;

	subtest $label => sub {
		ok ! eval { $class->read_string( $text ); 1 }, 'read_string dies';
		like $@, qr/\ASyntax error at line $line of the string: '\Q$quoted\E' at \Q$0\E line \d+/,
			'the message names the line and the caller';
		};
	}

subtest 'carriage returns' => sub {
	foreach my $row (
		[ 'CRLF line endings',    "[s]\r\na=1\r\n" ],
		[ 'CR line endings',      "[s]\ra=1\r" ],
		[ 'one CRLF',             "[s]\na=1\r\n" ],
		[ 'one at the end',       "a=1\r" ],
		[ 'one in a value',       "a=1\r2\n" ],
		[ 'one in quotes',        qq(a="1 \r; 2"\n) ],
		[ 'one in a comment',     "; \r\n" ],
		[ 'one before an error',  "a=1\r\nabc\n" ],
		[ 'one after an error',   "abc\na=1\r\n" ],
		) {
		my( $label, $text ) = @$row;
		my $line = __LINE__ + 1;
		ok ! eval { $class->read_string( $text ); 1 }, "$label: it dies";
		is $@, "Lines must end in newlines, but there's a carriage return in the string at $0 line $line.\n",
			"$label: the message";
		}
	};

subtest 'no text' => sub {
	ok ! eval { $class->read_string( undef ); 1 }, 'read_string dies for undef';
	like $@, qr/\ANo text to parse at \Q$0\E line \d+/, 'the message says there is no text';

	ok ! eval { $class->read_string(); 1 }, 'read_string dies with no argument';
	like $@, qr/\ANo text to parse at \Q$0\E line \d+/, 'the message says there is no text';
	};

subtest 'undecoded UTF-16 isn\'t special' => sub {
	is_deeply $class->read_string( "a\0=\0001\0" )->as_hash, { '.' => { "a\0" => "\0001\0" } },
		'NULs are characters';
	is_deeply $class->read_string( "\xFF\xFE=1\n" )->as_hash, { '.' => { "\xFF\xFE" => 1 } },
		'the bytes are a key';
	};

package Subclass {
	our @ISA = 'LinguINI';
	sub load ( $class, $text ) { return $class->read_string( $text ) }
	}

package LinguINI::Inside {
	sub load ( $text ) { return LinguINI->read_string( $text ) }
	}

subtest 'errors point at the first line outside LinguINI' => sub {
	my $line = __LINE__ + 1;
	ok ! eval { Subclass->load( 'abc' ); 1 }, 'a method in a subclass dies';
	is $@, "Syntax error at line 1 of the string: 'abc' at $0 line $line.\n", 'its caller\'s line';

	$line = __LINE__ + 1;
	ok ! eval { LinguINI::Inside::load( 'abc' ); 1 }, 'a sub in a LinguINI package dies';
	is $@, "Syntax error at line 1 of the string: 'abc' at $0 line $line.\n", 'its caller\'s line';
	};

# Test::More loads Carp, so these need their own processes
subtest 'dying leaves $! alone and doesn\'t load Carp' => sub {
	my $lib = $INC{'LinguINI.pm'} =~ s/LinguINI\.pm\z//r;

	my @rows = (
		[ 'write with a bad value', q{$config->set( 's', 'a', "x\n" ); $config->write( 'x.ini' )}, 'Could not write' ],
		[ 'write with no name',    q($config->write( '' )),                            'No file name' ],
		[ 'write with a reference', q($config->write( [] )),                           'Not an open filehandle' ],
		[ 'read_file',             q(LinguINI->read_file( '' )),                       'No file name' ],
		[ 'read_string',           q(LinguINI->read_string( undef )),                  'No text to parse' ],
		[ 'a syntax error',        q(LinguINI->read_string( 'abc' )),                  'Syntax error' ],
		);

	foreach my $row ( @rows ) {
		my( $label, $call, $message ) = @$row;
		my( $fh, $script ) = tempfile( UNLINK => 1 );
		print {$fh} <<~"PERL";
			use v5.36;
			use LinguINI;
			my \$config = LinguINI->read_string( "[s]\\na=1\\n" );
			\$! = 1;
			my \$lived = eval { $call; 1 };
			my \$after = \$! + 0;
			print join '|', exists \$INC{'Carp.pm'} ? 'loaded' : 'not loaded', \$after, \$@;
			PERL
		close $fh or die "Could not close '$script': $!";

		open my $out, '-|', $^X, "-I$lib", $script or die "Could not run perl: $!";
		like scalar readline( $out ), qr/\Anot loaded\|1\|\Q$message\E/, $label;
		ok close $out, 'the process worked';
		}
	};

done_testing();
