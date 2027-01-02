use v5.36;

use Test::More;

use Errno qw(EAGAIN);
use File::Temp qw(tempdir);
use IO::File;

use LinguINI;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI';
my $dir   = tempdir( CLEANUP => 1 );

sub make_file ( $name, $content ) {
	my $path = "$dir/$name";
	open my $fh, '>', $path or die "Could not create '$path': $!";
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Could not close '$path': $!";
	return $path;
	}

sub open_file ( $path, $mode = '<' ) {
	open my $fh, $mode, $path or die "Could not open '$path': $!";
	return $fh;
	}

# a pipe that doesn't block, so reading past what's in it fails
sub make_pipe ( $content ) {
	pipe my $reader, my $writer or die "Could not make a pipe: $!";
	$reader->blocking( 0 );
	syswrite $writer, $content;
	return ( $reader, $writer );
	}

# a handle with no file, whose good read leaves $! set
package TiedHandle {
	sub TIEHANDLE ( $class, $text ) { return bless \$text, $class }
	sub READLINE ( $self ) {
		-e '/no/such/file';
		return $$self;
		}
	}

subtest 'reads a file' => sub {
	my $path = make_file( 'plain.ini', "a=1\n[s]\nb=2\n" );
	is_deeply $class->read_file( $path )->as_hash, { '.' => { a => 1 }, s => { b => 2 } },
		'the config is right';
	};

subtest 'carriage returns' => sub {
	my $path = make_file( 'crlf.ini', "a=1\r\n[s]\r\nb=2\r\n" );
	my $message = q(Lines must end in newlines, but there's a carriage return in);

	ok ! eval { $class->read_file( $path ); 1 }, 'read_file dies';
	like $@, qr/\A$message \Q$path\E at \Q$0\E line /, 'the message names the file';
	ok ! eval { $class->read_fh( open_file( $path, '<:raw' ) ); 1 }, 'read_fh dies';
	like $@, qr/\A$message the filehandle at \Q$0\E line /, 'the message is right';

	is_deeply $class->read_fh( open_file( $path, '<:crlf' ) )->as_hash, { '.' => { a => 1 }, s => { b => 2 } },
		'a handle can convert them';
	};

package ScalarPath { use overload '""' => sub ( $self, @ ) { $$self }, fallback => 1; }

subtest 'reads a path object' => sub {
	my $path = make_file( 'object.ini', "a=1\n" );
	is_deeply $class->read_file( bless \$path, 'ScalarPath' )->as_hash, { '.' => { a => 1 } },
		'the config is right';
	};

subtest 'every method returns decoded strings' => sub {
	my $bytes = "[s\xC3\xA9]\nk\xC3\xA9 = v\xC3\xA9 \xE2\x98\xBA\n";
	my $path  = make_file( 'accented.ini', $bytes );
	my $text  = "[s\xE9]\nk\xE9 = v\xE9 \x{263A}\n";

	foreach my $row (
		[ 'read_file',   $class->read_file( $path ) ],
		[ 'read_fh',     $class->read_fh( open_file( $path ) ) ],
		[ 'read_string', $class->read_string( $text ) ],
		) {
		my( $method, $config ) = @$row;
		my( $section ) = $config->sections;
		my( $key )     = keys $config->as_hash->{$section}->%*;
		is length $section, 2, "$method: the section name's length";
		is length $key, 2, "$method: the key's length";
		is length $config->get( $section, $key ), 4, "$method: the value's length";
		is_deeply $config->as_hash, { "s\xE9" => { "k\xE9" => "v\xE9 \x{263A}" } }, "$method: the strings";
		}
	};

subtest 'every kind of handle gives the same strings' => sub {
	my $utf8     = make_file( 'layers.ini', "\xC3\xA9 = \xE2\x82\xAC\n" );
	my $expected = { '.' => { "\xE9" => "\x{20AC}" } };

	foreach my $mode (
		'<', '<:raw', '<:crlf', '<:utf8:bytes',
		) {
		is_deeply $class->read_fh( open_file( $utf8, $mode ) )->as_hash, $expected, $mode;
		}

	my $object = IO::File->new( $utf8, '<' ) or die "Could not open '$utf8': $!";
	is_deeply $class->read_fh( $object )->as_hash, $expected, 'an IO::File object';
	is_deeply $class->read_fh( *{ open_file( $utf8 ) }{IO} )->as_hash, $expected, 'an IO reference';
	};

subtest 'a byte order mark is ignored' => sub {
	my $path = make_file( 'bom.ini', "\xEF\xBB\xBFa=1\n" );

	foreach my $row (
		[ 'read_file', $class->read_file( $path ) ],
		[ 'read_fh', $class->read_fh( open_file( $path ) ) ],
		[ 'read_string', $class->read_string( "\x{FEFF}a=1\n" ) ],
		) {
		my( $label, $config ) = @$row;
		is_deeply $config->as_hash, { '.' => { a => 1 } }, $label;
		}
	};

subtest 'read_string takes characters' => sub {
	my $text = "[\x{263A}]\n\x{100} = \x{1F600}\n";
	my $copy = $text;
	is_deeply $class->read_string( $text )->as_hash, { "\x{263A}" => { "\x{100}" => "\x{1F600}" } },
		'wide characters';
	is $text, $copy, 'the string is unchanged';
	is $class->read_string( "a=\xC3\xA9" )->global( 'a' ), "\xC3\xA9", 'it doesn\'t decode';
	};

# Latin-1, a lone lead byte, an overlong form, a lone continuation byte, UTF-16
my @not_utf8 = ( "a=\xE9\n", "a=1\n; \xC3", "a=\xC0\xAF\n", "\x80=1\n", "\xFF\xFEa\0=\0001\0" );

subtest 'bytes that aren\'t UTF-8' => sub {
	foreach my $i ( 0 .. $#not_utf8 ) {
		my $path = make_file( "not_utf8_$i.ini", $not_utf8[$i] );

		my $line = __LINE__ + 1;
		ok ! eval { $class->read_file( $path ); 1 }, "read_file dies for text $i";
		like $@, qr/\ACould not read '\Q$path\E': it isn't UTF-8 bytes at \Q$0\E line $line\b/,
			'the message names the file and the caller';

		my $fh = open_file( $path );
		$line = __LINE__ + 1;
		ok ! eval { $class->read_fh( $fh ); 1 }, "read_fh dies for text $i";
		like $@, qr/\ACould not read the filehandle: it isn't UTF-8 bytes at \Q$0\E line $line\b/,
			'the message names the handle and the caller';
		}
	};

subtest 'reads from the current line' => sub {
	my $fh = open_file( make_file( 'current.ini', "a=1\nb=2\n" ) );
	my $first = <$fh>;
	is_deeply $class->read_fh( $fh )->as_hash, { '.' => { b => 2 } },
		'only the rest of the file is read';
	};

subtest 'leaves the handle open' => sub {
	my $fh = open_file( make_file( 'open.ini', "a=1\n" ) );
	$class->read_fh( $fh );
	ok close $fh, 'the caller can still close it';
	};

subtest 'reads other kinds of handles' => sub {
	my $content  = "a=1\n";
	my $path     = make_file( 'kinds.ini', $content );
	my $expected = { '.' => { a => 1 } };

	my $object = IO::File->new( $path, 'r' ) or die "Could not open '$path': $!";
	is_deeply $class->read_fh( $object )->as_hash, $expected, 'an IO::File object';

	open GLOB_HANDLE, '<', $path or die "Could not open '$path': $!";
	is_deeply $class->read_fh( *GLOB_HANDLE )->as_hash, $expected, 'a glob';
	close GLOB_HANDLE;

	open my $memory, '<', \$content or die "Could not open the string: $!";
	is_deeply $class->read_fh( $memory )->as_hash, $expected, 'an in-memory handle';
	};

subtest 'allows empty input' => sub {
	my $path = make_file( 'empty.ini', '' );
	is_deeply $class->read_file( $path )->as_hash, {}, 'an empty file';
	is_deeply $class->read_fh( open_file( $path ) )->as_hash, {}, 'a handle to an empty file';

	my $fh = open_file( make_file( 'finished.ini', "a=1\n" ) );
	my @lines = <$fh>;
	is_deeply $class->read_fh( $fh )->as_hash, {}, 'a handle already read to the end';
	is_deeply $class->read_fh( $fh )->as_hash, {}, 'the same handle again';
	};

subtest 'ignores the caller\'s $/' => sub {
	my $path     = make_file( 'separator.ini', "a=1\n\n[s]\nb=2\n" );
	my $expected = { '.' => { a => 1 }, s => { b => 2 } };

	foreach my $row ( [ 'paragraph mode', '' ], [ 'one-byte records', \1 ] ) {
		my( $label, $separator ) = @$row;
		local $/ = $separator;

		is_deeply $class->read_file( $path )->as_hash, $expected, "read_file in $label";
		is_deeply $class->read_fh( open_file( $path ) )->as_hash, $expected, "read_fh in $label";
		is $/, $separator, "\$/ is unchanged after $label";
		}
	};

subtest 'leaves the caller\'s $! alone' => sub {
	my $path = make_file( 'errno.ini', "a=1\n" );

	$! = 1;
	$class->read_file( $path );
	is $! + 0, 1, 'after read_file';

	my $fh = open_file( $path );
	$! = 1;
	$class->read_fh( $fh );
	is $! + 0, 1, 'after read_fh';

	# $! + 0 is read at once, since the test functions can change $!
	$! = 1;
	my $lived = eval { $class->read_file( "$dir/missing.ini" ); 1 };
	my $after = $! + 0;
	ok ! $lived, 'read_file dies';
	is $after, 1, 'after read_file dies';

	my $write_only = open_file( $path, '>>' );
	$! = 1;
	$lived = eval { $class->read_fh( $write_only ); 1 };
	$after = $! + 0;
	close $write_only;  # fails after the bad read, and would warn if left to perl
	ok ! $lived, 'read_fh dies';
	is $after, 1, 'after read_fh dies';
	};

subtest 'names the file in errors' => sub {
	my $path = make_file( 'broken.ini', "a=1\nabc\n" );
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_file( $path ); 1 }, 'read_file dies';
	like $@, qr/\ASyntax error at line 2 of \Q$path\E: 'abc' at \Q$0\E line $line\b/,
		'the message names the file and the caller';
	};

subtest 'names the handle in errors' => sub {
	my $fh = open_file( make_file( 'broken_handle.ini', "a=1\nabc\n" ) );
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_fh( $fh ); 1 }, 'read_fh dies';
	like $@, qr/\ASyntax error at line 2 of the filehandle: 'abc' at \Q$0\E line $line\b/,
		'the message names the handle and the caller';
	};

subtest 'can\'t open' => sub {
	my $path = "$dir/missing.ini";
	my $reason = do { local $!; open my $fh, '<', $path; "$!" };
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_file( $path ); 1 }, 'read_file dies';
	like $@, qr/\ACould not open '\Q$path\E': \Q$reason\E at \Q$0\E line $line\b/,
		'the message says why';
	};

subtest 'can\'t read' => sub {
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_file( $dir ); 1 }, 'read_file dies for a directory';
	like $@, qr/\ACould not (?:open|read) '\Q$dir\E': .+ at \Q$0\E line $line\b/,
		'the message names the path and the caller';

	my $path = make_file( 'write_only.ini', '' );
	my $fh   = open_file( $path, '>>' );
	$line = __LINE__ + 1;
	ok ! eval { $class->read_fh( $fh ); 1 }, 'read_fh dies for a write-only handle';
	like $@, qr/\ACould not read the filehandle: .+ at \Q$0\E line $line\b/,
		'the message names the handle and the caller';
	close $fh;  # fails after the bad read, and would warn if left to perl
	};

subtest 'a read that fails part way' => sub {
	plan skip_all => 'needs a non-blocking pipe' if $^O eq 'MSWin32';

	my $reason = do { local $! = EAGAIN; "$!" };

	my @rows = (
		[ 'bytes',        "a=1\nb=", ':raw' ],
		[ 'decoded text', "a=1\nb=", ':encoding(UTF-8)' ],
		[ 'no data',      '',        ':raw' ],
		);

	foreach my $row ( @rows ) {
		my( $label, $content, $layer ) = @$row;
		my( $reader, $writer ) = make_pipe( $content );
		binmode $reader, $layer;

		my $line = __LINE__ + 1;
		ok ! eval { $class->read_fh( $reader ); 1 }, "read_fh dies with $label";
		like $@, qr/\ACould not read the filehandle: \Q$reason\E at \Q$0\E line $line\b/,
			'the message says why';
		}

	my( $reader, $writer ) = make_pipe( "a=1\nb=" );
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_fh( *$reader ); 1 }, 'read_fh dies for a glob';
	like $@, qr/\ACould not read the filehandle: \Q$reason\E at \Q$0\E line $line\b/,
		'the message says why';

	SKIP: {
		# elsewhere, opening this path may give a handle that blocks
		skip '/dev/fd shares the non-blocking mode only on darwin', 2 unless $^O eq 'darwin';

		my( $reader, $writer ) = make_pipe( "a=1\nb=" );
		my $path = '/dev/fd/' . fileno $reader;
		my $line = __LINE__ + 1;
		ok ! eval { $class->read_file( $path ); 1 }, 'read_file dies';
		like $@, qr/\ACould not read '\Q$path\E': \Q$reason\E at \Q$0\E line $line\b/,
			'the message names the path';
		}
	};

subtest 'the reason for a failed read when IO::File isn\'t loaded' => sub {
	plan skip_all => 'needs a non-blocking pipe' if $^O eq 'MSWin32';

	# calling a method on the handle loads IO::File, which changes $!
	my $lib    = $INC{'LinguINI.pm'} =~ s/LinguINI\.pm\z//r;
	my $script = make_file( 'reason.pl', <<~'PERL' );
		use v5.36;
		use Fcntl qw(F_SETFL O_NONBLOCK);
		use LinguINI;
		pipe my $reader, my $writer or die "Could not make a pipe: $!";
		fcntl $reader, F_SETFL, O_NONBLOCK or die "Could not change the pipe: $!";
		syswrite $writer, "a=1\nb=";
		print $INC{'IO/File.pm'} ? 'loaded' : 'not loaded', "\n";
		eval { LinguINI->read_fh( $reader ) };
		print $@;
		PERL

	open my $out, '-|', $^X, "-I$lib", $script or die "Could not run perl: $!";
	my( $loaded, $message ) = readline $out;
	is $loaded, "not loaded\n", 'IO::File isn\'t loaded before the read';
	my $reason = do { local $! = EAGAIN; "$!" };
	like $message, qr/\ACould not read the filehandle: \Q$reason\E at /, 'the message says why';
	ok close $out, 'the process worked';
	};

subtest 'reads a whole pipe' => sub {
	my( $reader, $writer ) = make_pipe( "a=1\nb=2\n" );
	close $writer;
	is_deeply $class->read_fh( $reader )->as_hash, { '.' => { a => 1, b => 2 } },
		'the config is right';
	};

subtest 'reads a tied handle that leaves $! set' => sub {
	tie *TIED, 'TiedHandle', "a=1\n";
	my $config = eval { $class->read_fh( \*TIED ) };
	is $@, '', 'read_fh lives';
	is_deeply eval { $config->as_hash }, { '.' => { a => 1 } }, 'the config is right';
	untie *TIED;
	};

subtest 'the old name is gone' => sub {
	ok ! $class->can( 'read_handle' ), 'there is no read_handle';
	};

# it has to give bytes, and decoding twice never works for these
subtest 'a handle that decodes' => sub {
	local $SIG{__WARN__} = sub {};  # perl warns about the bad bytes too

	foreach my $row (
		[ 'an accent',            "a = caf\xC3\xA9\n",           ':utf8' ],
		[ 'an accent',            "a = caf\xC3\xA9\n",           ':encoding(UTF-8)' ],
		[ 'a wide character',     "a = \xE2\x98\xBA\n",          ':encoding(UTF-8)' ],
		[ 'Latin-1',              "a = caf\xE9\n",               ':encoding(cp1252)' ],
		[ 'a bad byte',           "a = caf\xE9\nb = 2\nc = 3\n", ':utf8' ],
		[ 'a cut off character',  "a = xy\xE2\x82",              ':utf8' ],
		) {
		my( $label, $bytes, $layer ) = @$row;
		my $fh = open_file( make_file( 'decodes.ini', $bytes ), "<$layer" );
		my $line = __LINE__ + 1;
		ok ! eval { $class->read_fh( $fh ); 1 }, "read_fh dies for $label through $layer";
		like $@, qr/\ACould not read the filehandle: it isn't UTF-8 bytes at \Q$0\E line $line\b/,
			'the message says so';
		}

	my $fh = open_file( make_file( 'decodes.ini', "a = 1\n" ), '<:encoding(UTF-8)' );
	is_deeply $class->read_fh( $fh )->as_hash, { '.' => { a => 1 } }, 'ASCII is the same either way';
	};

subtest 'a tied handle gives bytes' => sub {
	tie *TIED, 'TiedHandle', "a=\xC3\xA9\n";
	is $class->read_fh( \*TIED )->global( 'a' ), "\xE9", 'they\'re decoded';
	untie *TIED;

	open DECODING, '<:utf8', $0 or die "Could not open '$0': $!";
	tie *DECODING, 'TiedHandle', "a=\xC3\xA9\n";
	is $class->read_fh( \*DECODING )->global( 'a' ), "\xE9", 'tied over a handle that decodes';
	untie *DECODING;
	close DECODING;

	tie *TIED, 'TiedHandle', "a=\x{263A}\n";
	my $line = __LINE__ + 1;
	ok ! eval { $class->read_fh( \*TIED ); 1 }, 'text that\'s already decoded dies';
	like $@, qr/\ACould not read the filehandle: it isn't UTF-8 bytes at \Q$0\E line $line\b/, 'the message says so';
	untie *TIED;
	};

subtest 'reading loads nothing else' => sub {
	my $lib  = $INC{'LinguINI.pm'} =~ s/LinguINI\.pm\z//r;
	my $path = make_file( 'loads.ini', "\xEF\xBB\xBF\xC3\xA9 = \xE2\x98\xBA ; c\n" );
	my $script = make_file( 'loads.pl', <<~'PERL' );
		use v5.36;
		use LinguINI;
		my $before = join ',', sort keys %INC;
		LinguINI->read_file( $ARGV[0] );
		LinguINI->read_string( "a = 1 ; c\n" );
		my $after = join ',', sort keys %INC;
		print $before eq $after ? 'nothing' : $after;
		PERL

	open my $out, '-|', $^X, "-I$lib", $script, $path or die "Could not run perl: $!";
	is scalar readline( $out ), 'nothing', 'no other files';
	ok close $out, 'the process worked';
	};

subtest 'no file name' => sub {
	foreach my $row ( [ 'undef', undef ], [ 'an empty string', '' ] ) {
		my( $label, $path ) = @$row;
		my $line = __LINE__ + 1;
		ok ! eval { $class->read_file( $path ); 1 }, "read_file dies for $label";
		like $@, qr/\ANo file name at \Q$0\E line $line\b/, 'the message says there is no name';
		}

	my $line = __LINE__ + 1;
	ok ! eval { $class->read_file(); 1 }, 'read_file dies with no argument';
	like $@, qr/\ANo file name at \Q$0\E line $line\b/, 'the message says there is no name';
	};

subtest 'not a handle' => sub {
	my $closed = open_file( make_file( 'closed.ini', '' ) );
	close $closed;

	foreach my $row ( [ 'a file name', 'app.ini' ], [ 'undef', undef ], [ 'a closed handle', $closed ] ) {
		my( $label, $fh ) = @$row;
		my $line = __LINE__ + 1;
		ok ! eval { $class->read_fh( $fh ); 1 }, "read_fh dies for $label";
		like $@, qr/\ANot an open filehandle at \Q$0\E line $line\b/, 'the message says so';
		}

	my $line = __LINE__ + 1;
	ok ! eval { $class->read_fh(); 1 }, 'read_fh dies with no argument';
	like $@, qr/\ANot an open filehandle at \Q$0\E line $line\b/, 'the message says so';
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
