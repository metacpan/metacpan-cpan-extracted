use v5.36;

use Test::More;

use File::Temp qw(tempfile);

use LinguINI;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI';
my $text  = "name = app\n[server]\nport = 80\n[empty]\n";

subtest 'changes and creates keys' => sub {
	my $config = $class->read_string( $text );

	$config->set( 'server', 'port', 8080 );
	$config->set( 'server', 'host', 'example' );
	$config->set( $class->GLOBAL, 'name', 'other' );
	$config->section( 'empty' )->set( 'a', 1 );
	$config->section( 'server' )->set( 'port', 81 );
	$config->section( 'server' )->set( 'user', 'u' );
	$config->section( '.' )->set( 'version', 2 );
	$config->set( 'new', 'key', 'value' );

	is_deeply $config->as_hash, {
		'.'    => { name => 'other', version => 2 },
		server => { port => 81, host => 'example', user => 'u' },
		empty  => { a => 1 },
		new    => { key => 'value' },
		}, 'the data is right';
	};

subtest 'set returns true' => sub {
	my $config = $class->read_string( $text );

	is_deeply [ $config->set( 'server', 'port', 0 ) ], [ 1 ], 'on the object';
	is_deeply [ $config->section( 'server' )->set( 'port', '' ) ], [ 1 ], 'on a section';
	ok eval { $config->set( 'server', 'port', 0 ) or die "it returned false\n"; 1 }, 'set or die'
		or diag $@;
	ok eval { $config->section( 'server' )->set( 'port', 0 ) or die "it returned false\n"; 1 },
		'a section\'s set or die' or diag $@;
	};

subtest 'creates the first global key' => sub {
	my $config = $class->read_string( "[s]\n" );
	$config->set( $class->GLOBAL, 'a', 1 );
	is $config->global( 'a' ), 1, 'global';
	is $config->section( '.' )->get( 'a' ), 1, 'the global section';
	is_deeply [ $config->sections ], [ 's' ], 'no new named section';
	};

subtest 'the object and its sections share values' => sub {
	my $config  = $class->read_string( $text );
	my $section = $config->section( 'server' );

	$config->set( 'server', 'port', 1 );
	is $section->get( 'port' ), 1, 'the section sees the object\'s change';

	$section->set( 'port', 2 );
	is $config->get( 'server', 'port' ), 2, 'the object sees the section\'s change';
	};

subtest 'takes anything' => sub {
	my $config = $class->read_string( $text );

	foreach my $value ( '', 0, '#fff', 'a ; b', ' a ', '"q"', "\xE9", "\x{263A}", "a\nb", "\0", undef ) {
		my $label = defined $value ? $value =~ s{([^ -~])}{sprintf '\\x{%X}', ord $1}ger : 'undef';
		$config->set( 'server', 'port', $value );
		is $config->get( 'server', 'port' ), $value, "the object's set takes [$label]";
		$config->section( 'server' )->set( 'other', $value );
		is $config->get( 'server', 'other' ), $value, "a section's set takes [$label]";
		}

	$config->set( 'a]', 'b=c', 1 );
	is $config->get( 'a]', 'b=c' ), 1, 'write checks the names';
	};

subtest 'the bytes of a byte order mark are only characters' => sub {
	my $config = $class->read_string( "g=1\n" );
	ok eval { $config->set( '.', "\xEF\xBB\xBFk", 2 ); 1 }, 'set takes them';
	is $config->global( "\xEF\xBB\xBFk" ), 2, 'the key is set';
	};

subtest 'doesn\'t change the strings it\'s given' => sub {
	my $config = $class->read_string( $text );
	my @given = ( "s\xE9", "k\x{263A}", "v\xE9" );
	my @copy  = @given;
	$config->set( @given );
	$config->section( $given[0] )->set( @given[ 1, 2 ] );
	is_deeply \@given, \@copy, 'they\'re the same';
	};

subtest 'leaves the caller\'s variables alone' => sub {
	my $config = $class->read_string( $text );
	local $/ = \1;
	local $, = ',';
	local $\ = '!';

	$@ = "keep\n";
	$! = 1;
	$config->set( 'server', 'port', 2 );
	$config->section( 'server' )->set( 'host', 'h' );
	my @after = ( $@, $! + 0, ${$/}, $,, $\ );

	is_deeply \@after, [ "keep\n", 1, 1, ',', '!' ], 'nothing changed';
	is $config->get( 'server', 'port' ), 2, 'the value is set';
	};

subtest 'only write loads the writer' => sub {
	my $lib = $INC{'LinguINI.pm'} =~ s{LinguINI\.pm\z}{}r;
	my( $fh, $script ) = tempfile( UNLINK => 1 );
	print {$fh} <<~'PERL';
		use v5.36;
		use LinguINI;
		my $config = LinguINI->read_string( "[s]\na=1\n" );
		$config->section( 's' )->get( 'a' );
		$config->as_hash;
		$config->set( 's', 'a', 2 );
		$config->section( 's' )->set( 'a', 3 );
		my $before = exists $INC{'LinguINI/Writer.pm'} ? 'loaded' : 'not loaded';
		$config->write( \*STDOUT );
		print $before, ',', exists $INC{'LinguINI/Writer.pm'} ? 'loaded' : 'not loaded';
		PERL
	close $fh or die "Could not close '$script': $!";

	open my $out, '-|', $^X, "-I$lib", $script or die "Could not run perl: $!";
	is join( '', readline $out ) =~ tr{\r}{}dr, "[s]\na=3\nnot loaded,loaded", 'set doesn\'t load it';
	ok close $out, 'the process worked';
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
