use v5.36;

use Test::More;

use File::Spec::Functions qw(catfile);
use File::Temp qw(tempdir);
use JSON::PP ();

use LinguINI::Lint;

my $program = catfile( 'bin', 'lintguini' );
my $dir     = tempdir( CLEANUP => 1 );

sub make_file ( $name, $content ) {
	my $path = "$dir/$name";
	open my $fh, '>', $path or die "Could not create '$path': $!";
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Could not close '$path': $!";
	return $path;
	}

# the program's output, with the line endings of Windows as newlines
sub read_bytes ( $path ) {
	open my $fh, '<:raw', $path or die "Could not open '$path': $!";
	local $/;
	return scalar( readline $fh ) =~ s/\r\n/\n/gr;
	}

# the exit status, and the bytes of each output
sub run ( @args ) {
	my( $out, $err ) = ( "$dir/out", "$dir/err" );

	open my $old_out, '>&', \*STDOUT or die "Could not save STDOUT: $!";
	open my $old_err, '>&', \*STDERR or die "Could not save STDERR: $!";
	open STDOUT, '>', $out or die "Could not redirect STDOUT: $!";
	open STDERR, '>', $err or die "Could not redirect STDERR: $!";

	system $^X, '-Ilib', $program, @args;
	my $status = $?;

	open STDOUT, '>&', $old_out or die "Could not restore STDOUT: $!";
	open STDERR, '>&', $old_err or die "Could not restore STDERR: $!";

	return ( $status >> 8, read_bytes( $out ), read_bytes( $err ) );
	}

# bytes, with every type of problem
my $every = make_file( 'every.ini', join '',
	"port: 80\n",
	"; caf\xE9\n",
	"nul=\0\n",
	"name = 'Bob'\n",
	"name = caf\xC3\xA9 ;note\n",
	"Name = 1\xC2\xA0\n",
	"[server]\n",
	"[Server]\n",
	"[server]\n",
	"a = 1\r\n",
	"dir = C:\\dir\\\n",
	"port = 80\n",
	);

my @every_line = (
	"1: error: this isn't a key with a value, a section, or a comment: 'port: 80'",
	"2: error: the line has bytes that aren't UTF-8",
	"3: warning: the line has a NUL character",
	"4: warning: the value of 'name' in the global section has quotes, and LinguINI keeps them",
	"5: warning: 'name' in the global section is also on line 4, and only the last value counts",
	"5: warning: the value of 'name' in the global section looks like it has a comment, and LinguINI keeps it",
	"6: warning: 'Name' in the global section differs only in case from 'name' on line 4, and LinguINI keeps both",
	"6: warning: the value of 'Name' in the global section starts or ends with an odd space, and LinguINI keeps it",
	"8: warning: [Server] differs only in case from [server] on line 7, and LinguINI keeps both",
	"9: warning: [server] is also on line 7, and LinguINI merges them",
	"10: error: the line has a carriage return, and LinguINI takes only newlines",
	"12: warning: this line looks like the key 'port', but it's part of the value of 'dir' in [server]",
	);

my $good     = make_file( 'good.ini', "a=1\n" );
my $warnings = make_file( 'warnings.ini', "[s]\na=1\na=2\n" );
my $errors   = make_file( 'errors.ini', "abc\n" );
my $missing  = "$dir/missing.ini";

subtest 'the text for every type' => sub {
	my( $status, $out, $err ) = run( $every );
	is $status, 1, 'the exit status';
	is $out, join( '', map "$every:$_\n", @every_line ), 'a line for each problem';
	is $err, '', 'nothing on standard error';

	my %types = map { $_->{type} => 1 } LinguINI::Lint->check_file( $every )->@*;
	is scalar keys %types, 12, 'the file has every type';
	};

subtest 'the text for other keys and names' => sub {
	my $path = make_file( 'other.ini',
		"[s]\n\xC2\xA0k=1\n[t\xC2\xA0]\n[bad\nq='x'\n\xE2\x98\xBA\tb\x01\n" );
	my( $status, $out ) = run( $path );
	is $out, join( '', map "$path:$_\n",
		"2: warning: the key '\\x{A0}k' in [s] starts or ends with an odd space, and LinguINI keeps it",
		"3: warning: the section name [t\\x{A0}] starts or ends with an odd space, and LinguINI keeps it",
		"4: error: this isn't a key with a value, a section, or a comment: '[bad'",
		"5: warning: the value of 'q' has quotes, and LinguINI keeps them",
		"6: error: this isn't a key with a value, a section, or a comment: '\xE2\x98\xBA\\x{9}b\\x{1}'",
		), 'the output is UTF-8, with control characters shown';
	};

subtest 'the text for a [.] header' => sub {
	my $path = make_file( 'global.ini', "\xEF\xBB\xBF[.]\n [ . ] ;c\n[.] x\n" );
	my( $status, $out ) = run( $path );
	my $reserved = "'.' is reserved for the global section, so this can't be a section";
	is $out, join( '', map "$path:$_\n",
		"1: error: $reserved: '\\x{FEFF}[.]'",
		"2: error: $reserved: ' [ . ] ;c'",
		"3: error: this isn't a key with a value, a section, or a comment: '[.] x'",
		), 'the reason is given only when it\'s the problem';
	};

subtest 'characters that don\'t show' => sub {
	# a zero width space, a soft hyphen, a byte order mark, an ideographic
	# space, a line separator, and an ordinary space
	my $path = make_file( 'invisible.ini',
		"a\xE2\x80\x8Bb\xC2\xADc\xEF\xBB\xBFd\xE3\x80\x80e\xE2\x80\xA8f g\n" );
	my( $status, $out ) = run( $path );
	is $out, "$path:1: error: this isn't a key with a value, a section, or a comment: "
		. "'a\\x{200B}b\\x{AD}c\\x{FEFF}d\\x{3000}e\\x{2028}f g'\n", 'they\'re shown';
	};

subtest 'JSON' => sub {
	my( $status, $out, $err ) = run( '--json', $every, $warnings );
	is $status, 1, 'the exit status';
	is $err, '', 'nothing on standard error';
	is_deeply JSON::PP->new->utf8->decode( $out ),
		[ map LinguINI::Lint->check_file( $_ )->@*, $every, $warnings ],
		'the hashes are the module\'s, for all of the files';
	like $out, qr/"line":10\b/, 'line is a number';
	like $out, qr/"first":4\b/, 'first is a number';
	is $out =~ tr/\n//, 1, 'one line';
	};

subtest 'JSON for a clean file' => sub {
	is_deeply [ run( '--json', $good ) ], [ 0, "[]\n", '' ], 'an empty array';
	};

subtest 'JSON for text that UTF-8 can\'t hold' => sub {
	my $path = make_file( 'surrogate.ini', "\xED\xA0\x80=\xF4\x90\x80\x80\n\xED\xA0\x80=2\n" );
	my( $status, $out, $err ) = run( '--json', $path );
	like $out, qr/"key":"\\ud800"/, 'a surrogate is escaped';
	is $err, '', 'nothing on standard error';

	( $status, $out, $err ) = run( $path );
	like $out, qr/'\\x\{D800\}'/, 'a surrogate is shown in text';
	is $err, '', 'nothing on standard error';
	};

subtest 'a path that isn\'t ASCII' => sub {
	my $path = make_file( "caf\xC3\xA9.ini", "abc\n" );
	my( $status, $out ) = run( $path );
	like $out, qr/\A\Q$path\E:1: error: /, 'the text has the same bytes';

	( $status, $out ) = run( '--json', $path );
	my $name = $path;
	utf8::decode( $name );
	is( JSON::PP->new->utf8->decode( $out )->[0]{file}, $name, 'the JSON has the decoded name' );
	};

subtest 'exit statuses' => sub {
	is_deeply [ run( $good ) ], [ 0, '', '' ], 'a clean file';
	is( ( run( $warnings ) )[0], 0, 'only warnings' );
	is( ( run( $errors ) )[0], 1, 'an error' );
	is( ( run( $good, $errors, $warnings ) )[0], 1, 'an error in one of several files' );

	my( $status, $out, $err ) = run( $missing, $errors, $dir, $warnings );
	is $status, 2, 'a file that can\'t be read';
	is $out, "$errors:1: error: this isn't a key with a value, a section, or a comment: 'abc'\n"
		. "$warnings:3: warning: 'a' in [s] is also on line 2, and only the last value counts\n",
		'the other files are checked';
	like $err, qr/\Alintguini: Could not open '\Q$missing\E': [^\n]+\nlintguini: Could not (?:open|read) '\Q$dir\E': [^\n]+\n\z/,
		'the reasons are on standard error';
	unlike $err, qr/ line \d/, 'with no line of the program';

	( $status, $out ) = run( '--json', $missing );
	is $status, 2, 'a missing file with --json';
	is $out, "[]\n", 'there is still an array';
	};

subtest 'how to use it' => sub {
	my $usage = qr/\AUsage: lintguini /m;

	foreach my $row ( [ 'no arguments' ], [ 'only --json', '--json' ] ) {
		my( $label, @args ) = @$row;
		my( $status, $out, $err ) = run( @args );
		is $status, 2, "$label: the exit status";
		is $out, '', "$label: nothing on standard output";
		like $err, $usage, "$label: the usage is on standard error";
		}

	my( $status, $out, $err ) = run( '--nope', $good );
	is $status, 2, 'an unknown option: the exit status';
	is $out, '', 'an unknown option: nothing on standard output';
	like $err, qr/Unknown option: nope\nUsage: /, 'an unknown option: the reason';

	( $status, $out, $err ) = run( '--help' );
	is $status, 0, '--help: the exit status';
	like $out, $usage, '--help: the usage is on standard output';
	is $err, '', '--help: nothing on standard error';
	};

done_testing();
