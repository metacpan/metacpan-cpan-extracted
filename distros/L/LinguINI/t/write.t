use v5.36;

use Test::More;

use File::Temp qw(tempdir);
use IO::File;
use Time::HiRes qw(time);

use LinguINI;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI';
my $dir   = tempdir( CLEANUP => 1 );
my $count = 0;

sub make_file ( $content ) {
	my $path = "$dir/" . $count++ . '.ini';
	open my $fh, '>:raw', $path or die "Could not create '$path': $!";
	print {$fh} $content;
	close $fh or die "Could not close '$path': $!";
	return $path;
	}

sub slurp ( $path ) {
	open my $fh, '<:raw', $path or die "Could not open '$path': $!";
	local $/;
	return scalar readline $fh;
	}

# write to a new path and return what's there
sub written ( $config ) {
	my $path = "$dir/" . $count++ . '.out';
	$config->write( $path );
	return slurp( $path );
	}

subtest 'set, write, and read again' => sub {
	my $path = make_file( "[s]\n\xC3\xA9 = 1 ; c\n" );
	my $config = $class->read_file( $path );
	$config->set( 's', "\xE9", "caf\xE9" );
	$config->set( "\x{263A}", 'k', "\xE9" );
	$config->write( $path );

	is slurp( $path ), "[s]\n\xC3\xA9=caf\xC3\xA9\n\n[\xE2\x98\xBA]\nk=\xC3\xA9\n", 'the bytes';
	is_deeply $class->read_file( $path )->as_hash,
		{ s => { "\xE9" => "caf\xE9" }, "\x{263A}" => { k => "\xE9" } }, 'the data';
	};

# write puts the keys of a section in any order, so sort them to compare
sub sort_keys ( $output ) {
	return join "\n", map {
		my @lines = split /^/;
		my $header = /\A\[/ ? shift @lines : '';
		join '', $header, sort @lines;
		} split /(?<=\n)\n/, $output;
	}

# label, text, the set calls, the output with its keys sorted
my @table = (
	[ 'sections in the same order, with no comments', "; about\n[zebra]\nb=2 ; note\na=1\n\n[ant]\nc=3\n# end\n", [],
		"[zebra]\na=1\nb=2\n\n[ant]\nc=3\n" ],
	[ 'global keys come first', "z=1\na=2\n[!s]\nk=3\n", [], "a=2\nz=1\n\n[!s]\nk=3\n" ],
	[ 'no spaces around names and values', "  a  =  x y  \n[ s ]\n\tb\t= c\n", [], "a=x y\n\n[s]\nb=c\n" ],
	[ 'a changed value', "[s]\na = 1 ; c\nb = 2\n", [ [ 's', 'a', 'x y' ] ], "[s]\na=x y\nb=2\n" ],
	[ 'new keys and sections', "[s]\nb=1\n", [ [ 's', 'a', '2' ], [ 'n', 'k', '3' ], [ '.', 'g', '4' ] ],
		"g=4\n\n[s]\na=2\nb=1\n\n[n]\nk=3\n" ],
	[ 'repeated keys and sections', "[s]\na=1\na=2\n[t]\n[s]\nb=3\n", [], "[s]\na=2\nb=3\n\n[t]\n" ],
	[ 'sections with no keys', "[b]\n[a]\n", [], "[b]\n\n[a]\n" ],
	[ 'a repeated section stays where it was first', "[c]\n[b]\n[a]\n[c]\nk=1\n", [], "[c]\nk=1\n\n[b]\n\n[a]\n" ],
	[ 'new sections in the order they were set', "[m]\n", [ [ 'z', 'k', '1' ], [ 'a', 'k', '2' ], [ 'z', 'j', '3' ] ],
		"[m]\n\n[z]\nj=3\nk=1\n\n[a]\nk=2\n" ],
	[ 'an empty value', "a = \n", [], "a=\n" ],
	[ 'no data', "; c\n\n", [], '' ],
	[ 'nothing at all', '', [], '' ],
	[ 'a byte order mark', "\x{FEFF}a=1\n", [], "a=1\n" ],
	[ 'comment markers that aren\'t comments', "a=; x\nb ;=1\nc=#fff\n[d ;]\n", [],
		"a=; x\nb ;=1\nc=#fff\n\n[d ;]\n" ],
	[ 'characters over 0xFF', "[\xE9]\n\x{263A}=\x{1F600}\n", [], "[\xC3\xA9]\n\xE2\x98\xBA=\xF0\x9F\x98\x80\n" ],
	);

foreach my $row ( @table ) {
	my( $label, $text, $sets, $expected ) = @$row;

	subtest $label => sub {
		my $config = $class->read_string( $text );
		$config->set( @$_ ) foreach @$sets;
		my $data = $config->as_hash;
		my $output = written( $config );
		is sort_keys( $output ), $expected, 'the output is right';
		is sort_keys( written( $config ) ), $expected, 'a second write is the same';
		utf8::decode( $output );
		is_deeply $class->read_string( $output )->as_hash, $data, 'it reads back the same';
		};
	}

subtest 'every way of reading keeps the order of the sections' => sub {
	my $text = join "\n", map "[$_]\n", qw(q c x a z b);
	my $path = make_file( $text );
	is written( $class->read_string( $text ) ), $text, 'read_string';
	is written( $class->read_file( $path ) ), $text, 'read_file';
	is written( $class->read_fh( open_source( '<', $path ) ) ), $text, 'read_fh';
	};

subtest 'keeps a file\'s permissions' => sub {
	plan skip_all => 'needs Unix permissions' if $^O eq 'MSWin32';
	my $path = make_file( "a=1\n" );
	chmod 0640, $path or die "Could not change '$path': $!";
	my $config = $class->read_file( $path );
	$config->set( '.', 'a', 2 );
	$config->write( $path );
	is +( stat $path )[2] & 07777, 0640, 'the mode is the same';
	};

subtest 'writes through a symlink' => sub {
	plan skip_all => 'needs symlinks' unless eval { symlink '', ''; 1 };
	my $path = make_file( "a=1\n" );
	my $link = "$dir/link.ini";
	symlink $path, $link or plan skip_all => "could not make a symlink: $!";
	my $config = $class->read_file( $link );
	$config->set( '.', 'a', 2 );
	$config->write( $link );
	ok -l $link, 'it is still a symlink';
	is slurp( $path ), "a=2\n", 'the target has the new text';
	};

package ArrayPath { use overload '""' => sub ( $self, @ ) { $self->[0] }, fallback => 1; }
package ScalarPath { use overload '""' => sub ( $self, @ ) { $$self }, fallback => 1; }

subtest 'writes to a path object' => sub {
	my $config = $class->read_string( "a=1\n" );

	foreach my $row ( [ 'ArrayPath', sub ( $path ) { [ $path ] } ], [ 'ScalarPath', sub ( $path ) { \$path } ] ) {
		my( $name, $make ) = @$row;
		my $path = "$dir/$name.ini";
		$config->write( bless $make->( $path ), $name );
		is slurp( $path ), "a=1\n", $name;
		}

	my $temp = File::Temp->new( DIR => $dir );
	binmode $temp;
	$config->write( $temp );
	close $temp or die "Could not close: $!";
	is slurp( "$temp" ), "a=1\n", 'a File::Temp object is a handle';
	};

sub open_source ( $mode, $path ) {
	open my $fh, $mode, $path or die "Could not open '$path': $!";
	return $fh;
	}

subtest 'text from each kind of handle goes to a path' => sub {
	my $bytes = "name=caf\xC3\xA9\n";
	my $source = make_file( $bytes );

	foreach my $row (
		[ 'a lexical handle',    sub { open_source( '<', $source ) } ],
		[ 'an IO reference',     sub { *{ open_source( '<', $source ) }{IO} } ],
		[ 'an IO::File object',  sub { IO::File->new( $source, '<' ) } ],
		[ 'a glob',              sub { open SOURCE_GLOB, '<', $source or die; *SOURCE_GLOB } ],
		[ 'an in-memory handle', sub { open my $fh, '<', \$bytes or die; $fh } ],
		) {
		my( $label, $open ) = @$row;
		is written( $class->read_fh( $open->() ) ), $bytes, $label;
		}
	close SOURCE_GLOB;  # Windows can't remove an open file
	};

subtest 'writes to each kind of handle' => sub {
	my $config = $class->read_string( "a = \xE9\x{20AC}\n" );
	my $utf8   = "a=\xC3\xA9\xE2\x82\xAC\n";

	# what a handle with no layer of its own does with a newline
	my $plain = make_file( '' );
	my $newline = open_source( '>', $plain );
	print {$newline} "\n";
	close $newline or die "Could not close '$plain': $!";
	$newline = slurp( $plain );

	foreach my $row (
		[ '>',                       $utf8 =~ s/\n/$newline/r ],
		[ '>:raw',                   $utf8 ],
		[ '>:crlf',                  $utf8 =~ s/\n/\r\n/r ],
		[ '>:raw:utf8',              $utf8 ],
		[ '>:raw:utf8:bytes',        $utf8 ],
		[ '>:raw:encoding(UTF-8)',   $utf8 ],
		[ '>:raw:encoding(cp1252)',  "a=\xE9\x80\n" ],
		) {
		my( $mode, $expected ) = @$row;
		my $path = make_file( '' );
		my $fh = open_source( $mode, $path );
		$config->write( $fh );
		close $fh or die "Could not close '$path': $!";
		is slurp( $path ), $expected, $mode;
		}

	my $memory = '';
	open my $fh, '>', \$memory or die "Could not open the string: $!";
	$config->write( *{$fh}{IO} );
	close $fh;
	is $memory, $utf8, 'an in-memory IO reference';
	};

package TiedOutput {
	sub TIEHANDLE ( $class, $output ) { return bless \$output, $class }
	sub PRINT ( $self, @text ) { $$$self .= join '', @text; return 1 }
	}

subtest 'writes bytes to a tied handle' => sub {
	my $config = $class->read_string( "a = \xE9\n" );

	my $output = '';
	tie *OUT, 'TiedOutput', \$output;
	$config->write( \*OUT );
	untie *OUT;
	is $output, "a=\xC3\xA9\n", 'UTF-8';

	open OUT_OPEN, '>:utf8', make_file( '' ) or die "Could not open: $!";
	$output = '';
	tie *OUT_OPEN, 'TiedOutput', \$output;
	$config->write( \*OUT_OPEN );
	untie *OUT_OPEN;
	close OUT_OPEN;
	is $output, "a=\xC3\xA9\n", 'tied over a handle that encodes';
	};

subtest 'writes to a handle' => sub {
	my $config = $class->read_string( "a=1\n" );
	my $path = "$dir/handle.out";
	open my $fh, '>:raw', $path or die "Could not open '$path': $!";
	print {$fh} "; before\n";
	$config->write( $fh );
	print {$fh} "; after\n";
	ok close $fh, 'the handle stays open';
	is slurp( $path ), "; before\na=1\n; after\n", 'it writes at the current position';

	my $object = IO::File->new( "$dir/object.out", '>:raw' ) or die "Could not open: $!";
	$config->write( $object );
	$object->close;
	is slurp( "$dir/object.out" ), "a=1\n", 'an IO::File object';

	my $memory = '';
	open GLOB_HANDLE, '>', \$memory or die "Could not open the string: $!";
	$config->write( *GLOB_HANDLE );
	close GLOB_HANDLE;
	is $memory, "a=1\n", 'a glob';
	};

subtest 'writes decoded text to a handle' => sub {
	my $path = make_file( "\xEF\xBB\xBF; \xE2\x98\xBA\n\xC3\xA9 = \xC3\xA9 ; c\n" );
	open my $in, '<:raw', $path or die "Could not open '$path': $!";
	my $config = $class->read_fh( $in );
	$config->set( '.', "\xE9", "\x{263A}" );

	open my $out, '>:raw:encoding(UTF-8)', "$dir/decoded.out" or die "Could not open: $!";
	$config->write( $out );
	ok close $out, 'the handle stays open';
	is slurp( "$dir/decoded.out" ), "\xC3\xA9=\xE2\x98\xBA\n",
		'the bytes are right';
	};

subtest 'how perl stores a string doesn\'t matter' => sub {
	my $text = "a=\xE9\n";
	is written( $class->read_string( $text ) ), "a=\xC3\xA9\n", 'downgraded';
	utf8::upgrade( $text );
	is written( $class->read_string( $text ) ), "a=\xC3\xA9\n", 'upgraded';
	};

subtest 'write returns true' => sub {
	my $config = $class->read_string( "a=1\n" );
	my $memory = '';
	open my $fh, '>:raw', \$memory or die "Could not open the string: $!";

	is_deeply [ $config->write( "$dir/true.out" ) ], [ 1 ], 'to a path';
	is_deeply [ $config->write( $fh ) ], [ 1 ], 'to a handle';
	ok eval { $config->write( "$dir/true.out" ) or die "it returned false\n"; 1 }, 'write or die'
		or diag $@;
	};

subtest 'no file name' => sub {
	my $config = $class->read_string( "a=1\n" );

	foreach my $row ( [ 'undef', undef ], [ 'an empty string', '' ] ) {
		my( $label, $path ) = @$row;
		my $line = __LINE__ + 1;
		ok ! eval { $config->write( $path ); 1 }, "write dies for $label";
		like $@, qr/\ANo file name at \Q$0\E line $line\b/, 'the message says there is no name';
		}

	my $line = __LINE__ + 1;
	ok ! eval { $config->write; 1 }, 'write dies with no argument';
	like $@, qr/\ANo file name at \Q$0\E line $line\b/, 'the message says there is no name';
	};

subtest 'not an open filehandle' => sub {
	my $config = $class->read_string( "a=1\n" );
	open my $closed, '<', $0 or die "Could not open '$0': $!";
	close $closed;
	open CLOSED_GLOB, '<', $0 or die "Could not open '$0': $!";
	close CLOSED_GLOB;
	my $string = '';

	foreach my $row (
		[ 'a closed handle', $closed ], [ 'a closed glob', *CLOSED_GLOB ],
		[ 'a string reference', \$string ], [ 'an array reference', [] ],
		) {
		my( $label, $target ) = @$row;
		my $line = __LINE__ + 1;
		ok ! eval { $config->write( $target ); 1 }, "write dies for $label";
		like $@, qr/\ANot an open filehandle at \Q$0\E line $line\b/, 'the message says so';
		}
	};

subtest 'can\'t open' => sub {
	my $config = $class->read_string( "a=1\n" );
	my $reason = do { local $!; open my $fh, '>', $dir; "$!" };
	my $line = __LINE__ + 1;
	ok ! eval { $config->write( $dir ); 1 }, 'write dies for a directory';
	like $@, qr/\ACould not open '\Q$dir\E': \Q$reason\E at \Q$0\E line $line\b/, 'the message says why';
	};

subtest 'can\'t print' => sub {
	my $config = $class->read_string( "a=1\n" );
	open my $fh, '<', $0 or die "Could not open '$0': $!";

	local $SIG{__WARN__} = sub {};  # perl warns about the read-only handle
	my $line = __LINE__ + 1;
	ok ! eval { $config->write( $fh ); 1 }, 'write dies';
	like $@, qr/\ACould not write the filehandle: .+ at \Q$0\E line $line\b/, 'the message says why';
	};

subtest 'can\'t close' => sub {
	plan skip_all => 'needs /dev/full' unless -c '/dev/full';
	my $config = $class->read_string( "a=1\n" );
	my $line = __LINE__ + 1;
	ok ! eval { $config->write( '/dev/full' ); 1 }, 'write dies';
	like $@, qr/\ACould not write '\/dev\/full': .+ at \Q$0\E line $line\b/, 'the message says why';
	};

subtest 'wide characters to a path' => sub {
	my $path = make_file( "old\n" );
	my $config = $class->read_string( "a=1\n" );
	$config->set( '.', 'a', "\x{263A}" );
	$config->write( $path );
	is slurp( $path ), "a=\xE2\x98\xBA\n", 'they\'re encoded';
	};

subtest 'leaves the caller\'s variables alone' => sub {
	my $config = $class->read_string( "a=1\n[s]\n" );
	$config->set( 's', 'b', 2 );
	my $path = "$dir/variables.out";
	open my $fh, '>:raw', "$dir/variables_handle.out" or die "Could not open: $!";

	{
	local $/ = \1;
	local $, = ',';
	local $\ = '!';

	$@ = "keep\n";
	$! = 1;
	$config->write( $path );
	$config->write( $fh );
	my @after = ( $@, $! + 0, ${$/}, $,, $\ );
	is_deeply \@after, [ "keep\n", 1, 1, ',', '!' ], 'nothing changed';

	$! = 1;
	my $lived = eval { $config->write( $dir ); 1 };
	my $after = $! + 0;
	is $after, 1, 'after write dies';
	}

	close $fh;
	is slurp( $path ), "a=1\n\n[s]\nb=2\n", 'they don\'t change the output';
	is slurp( "$dir/variables_handle.out" ), "a=1\n\n[s]\nb=2\n", 'nor the output to a handle';
	};

subtest 'reading a handle leaves $@ alone' => sub {
	open my $fh, '<', make_file( "a=1\n" ) or die "Could not open: $!";
	$@ = "keep\n";
	$class->read_fh( $fh );
	is $@, "keep\n", '$@ is unchanged';
	};

subtest 'the first write in a process' => sub {
	my $lib = $INC{'LinguINI.pm'} =~ s/LinguINI\.pm\z//r;
	my $script = make_file( <<~'PERL' );
		use v5.36;
		use LinguINI;
		my $config = LinguINI->read_string( "a=1\n" );
		my $before = exists $INC{'LinguINI/Writer.pm'} ? 'loaded' : 'not loaded';
		$@ = "keep";
		$! = 1;
		$config->write( $ARGV[0] );
		my @after = ( $! + 0, $@ );
		my $now = exists $INC{'LinguINI/Writer.pm'} ? 'loaded' : 'not loaded';
		print join ',', $before, $now, @after;
		PERL

	open my $out, '-|', $^X, "-I$lib", $script, "$dir/first.out" or die "Could not run perl: $!";
	is scalar readline( $out ), 'not loaded,loaded,1,keep', '$! and $@ are unchanged';
	ok close $out, 'the process worked';
	};

subtest 'every kind of syntax' => sub {
	my @texts = (
		"a=1\n[s]\nb=2\n", "[s]\nb=2\n", "a=1\n[_]\na=2\n", "  [ s t ] \t\n\t a b \t=  c d \t\n", "a=1\xA0\n",
		"a=\nb = \n", "[0]\n0=0\n", "a=b=c\n", "; x=1\n  # y=2 ; z\na=1\n", "[s] ; c\n[t];c\n[u] # c\n",
		"a=1 ; c\nb=2\t#\tc\nc=3 ;\nd = ; c\n", "a = #fff\nb=http://h/#f\nc=x;y\nd=1 ;c\ne=; x\n",
		qq(a="x\\n"\n), "a[]=1\n", "a=1\na=2\n", "[s]\na=1\n[t]\n[s]\nb=2\n", "[s]\na=1\nA=2\n[S]\n",
		"\x{FEFF}[s]\na=\xE9\n", "\x{FEFF}a=\x{263A}\n", "[.a]\n[a.]\n[..]\n",
		'', "\n \t\n\n",
		);

	foreach my $text ( @texts ) {
		my $config = $class->read_string( $text );
		my $data = $config->as_hash;
		foreach my $name ( sort keys %$data ) {
			$config->set( $name, $_, 'changed' ) foreach sort keys $data->{$name}->%*;
			$config->set( $name, 'added', 'new' );
			}
		$config->set( '.', 'global', 'g' );
		$config->set( 'another', 'key', '' );

		open my $fh, '>', \my $output or die "Could not open the string: $!";
		$config->write( $fh );
		close $fh;
		utf8::decode( $output );

		is_deeply $class->read_string( $output )->as_hash, $config->as_hash,
			'it reads back the same: ' . $text =~ s/([^ -~])/sprintf '\\x{%X}', ord $1/ger;
		}
	};

# the bytes that write gives a handle
sub output_of ( $config ) {
	my $output = '';
	open my $fh, '>:raw', \$output or die "Could not open the string: $!";
	$config->write( $fh );
	close $fh;
	return $output;
	}

subtest 'random texts' => sub {
	my @pieces = (
		'a', 'A', 'b', ' ', ' ', "\t", '=', '=', ';', '#', '[', ']', '.', '"', "\n", "\n", "\n", "\r", "\r\n",
		"k=v\n", "[s]\n", ' ; ', "\xE9", "\x{263A}", "\x{FEFF}", "\xA0",
		);
	my @names  = ( '.', 'a', 'b', 's', "\xE9" );
	my @values = ( '', '1', 'x y', '#fff', 'a;b', "\x{263A}", ' a ', 'a ; b', '"a"', 'a " ; \\', '\\' );
	srand 1;

	my( $good, @differ ) = ( 0 );
	while( $good < 2_000 ) {
		my $text = join '', map $pieces[ rand @pieces ], 1 .. rand 16;
		my $config = eval { $class->read_string( $text ) } or next;
		# a byte order mark that isn't at the start of the file is part of a key,
		# and is lost if the key comes first in the output
		next if grep /\A\x{FEFF}/, map keys %$_, values $config->as_hash->%*;
		$good++;

		my $unchanged = output_of( $config );
		utf8::decode( $unchanged );
		push( @differ, [ 'no changes', $text ] ), next
			unless eq_hash( $class->read_string( $unchanged )->as_hash, $config->as_hash );

		foreach ( 1 .. 1 + rand 4 ) {
			# change a key that's there, or set one that may not be
			my $data = $config->as_hash;
			my @there = map { my $s = $_; map [ $s, $_ ], sort keys $data->{$s}->%* }
				sort keys %$data;
			my( $section, $key ) = @there && rand 2 < 1 ? $there[ rand @there ]->@*
				: ( $names[ rand @names ], $names[ 1 + rand( @names - 1 ) ] );
			$config->set( $section, $key, $values[ rand @values ] );
			}

		my $output = output_of( $config );
		my $decoded = $output;
		utf8::decode( $decoded );
		my $read = $class->read_string( $decoded )->as_hash;
		push( @differ, [ 'read back', $text ] ), next
			unless eq_hash( $read, $config->as_hash );
		push @differ, [ 'written again', $text ]
			unless sort_keys( output_of( $class->read_string( $decoded ) ) ) eq sort_keys( $output );
		}

	is_deeply \@differ, [], 'no text differs';
	};

subtest 'long lines' => sub {
	my $n = 50_000;

	foreach my $row (
		[ 'spaces before a value', 'a=' . ' ' x $n . 'b' ],
		[ 'spaces after a value',  'a=b' . ' ' x $n ],
		[ 'many comment markers',  'a=b' . ' ;x' x $n ],
		[ 'spaces in a header',    '[' . ' ' x $n . 'a' . ' ' x $n . ']' ],
		[ 'a name with spaces',    '[' . 'a ' x $n . 'a]' ],
		[ 'many sections',         join '', map "[$_]\n", 1 .. $n ],
		[ 'many blank lines',      " \n" x ( 2 * $n ) ],
		[ 'many comments',         "; c\n" x ( 2 * $n ) ],
		) {
		my( $label, $text ) = @$row;
		# then with a wide character, so that perl keeps the text as UTF-8
		foreach my $case ( [ $label, $text ], [ "decoded $label", "; \x{263A}\n$text" ] ) {
			my $config = $class->read_string( $case->[1] );
			$config->set( "new $_", 'a', "\xE9" ) foreach 1 .. 100;
			my $start = time;
			written( $config );
			cmp_ok time - $start, '<', 2, "writing $case->[0] finishes quickly";
			}
		}
	};

subtest 'many changes to decoded text' => sub {
	my $n = 25_000;

	foreach my $row (
		[ 'changed values', join( '', map "k$_ = \x{263A}\n", 1 .. $n ), sub ( $i ) { '.', "k$i", 'new' } ],
		[ 'new keys',       join( '', map "[s$_]\na=\x{263A}\n", 1 .. $n ), sub ( $i ) { "s$i", 'b', 'new' } ],
		) {
		my( $label, $text, $change ) = @$row;
		my $config = $class->read_string( $text );
		$config->set( $change->( $_ ) ) foreach 1 .. $n;
		open my $fh, '>:encoding(UTF-8)', \my $output or die "Could not open the string: $!";
		my $start = time;
		$config->write( $fh );
		cmp_ok time - $start, '<', 2, "writing $label finishes quickly";
		}
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
