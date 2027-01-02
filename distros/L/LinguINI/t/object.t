use v5.36;

use Test::More;

use File::Temp qw(tempfile);
use Scalar::Util qw(blessed);

use LinguINI;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my $class = 'LinguINI';
my $text  = "name = app\n[server]\nport = 80\n[empty]\n";
my $data  = { '.' => { name => 'app' }, server => { port => 80 }, empty => {} };

package MySubclass { our @ISA = ('LinguINI') }

sub make_file ( $content ) {
	my( $fh, $path ) = tempfile( UNLINK => 1 );
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Could not close '$path': $!";
	return $path;
	}

subtest 'the global key' => sub {
	is $class->GLOBAL, '.', 'GLOBAL is a period';
	is $class->read_string( $text )->GLOBAL, '.', 'an object has it too';
	};

subtest 'gets values' => sub {
	my $config = $class->read_string( $text );
	isa_ok $config, $class;
	is $config->get( 'server', 'port' ), 80, 'get';
	is $config->section( 'server' )->get( 'port' ), 80, 'section and get';
	is $config->global( 'name' ), 'app', 'global';
	is $config->get( '.', 'name' ), 'app', 'get with the global key';
	is $config->section( $class->GLOBAL )->get( 'name' ), 'app', 'a section for the global keys';
	is_deeply [ sort $config->sections ], [ qw(empty server) ], 'the sections don\'t include the global key';
	};

subtest 'sections are in the order they were defined' => sub {
	my $config = $class->read_string( "g=1\n[q]\n[c]\na=1\n[x]\n[c]\nb=2\n[a]\n" );
	is_deeply [ $config->sections ], [ qw(q c x a) ], 'from the text, with a repeated one in its first place';

	$config->set( $_, 'k', 1 ) foreach qw(z c b);
	is_deeply [ $config->sections ], [ qw(q c x a z b) ], 'new ones go at the end';

	$_ = 'changed' foreach $config->sections;
	is_deeply [ $config->sections ], [ qw(q c x a z b) ], 'changing the list doesn\'t change the object';
	};

subtest 'counts sections in scalar context' => sub {
	is scalar( $class->read_string( $text )->sections ), 2, 'the global keys aren\'t counted';
	is scalar( $class->read_string( "a=1\n" )->sections ), 0, 'only global keys';
	is scalar( $class->read_string( '' )->sections ), 0, 'nothing at all';
	};

subtest 'things that aren\'t there' => sub {
	my $config = $class->read_string( $text );

	foreach my $row (
		[ 'an unknown section', 'nope', 'port' ],
		[ 'an unknown key',     'server', 'nope' ],
		[ 'an empty section',   '', 'name' ],
		[ 'an empty key',       'server', '' ],
		) {
		my( $label, $section, $key ) = @$row;
		is_deeply [ $config->get( $section, $key ) ], [ undef ], "get gives undef for $label";
		}

	is_deeply [ $config->global( 'nope' ) ], [ undef ], 'global gives undef for an unknown key';
	is_deeply [ $config->section( 'nope' ) ], [ undef ], 'section gives undef for an unknown name';
	is_deeply [ $config->section( 'server' )->get( 'nope' ) ], [ undef ],
		'a section gives undef for an unknown key';

	my $empty = $config->section( 'empty' );
	ok $empty, 'a section with no keys is an object';
	is_deeply [ $empty->get( 'x' ) ], [ undef ], 'it gives undef';

	is_deeply $config->as_hash, $data, 'nothing was added';
	};

subtest 'no global keys' => sub {
	my $config = $class->read_string( "[s]\na=1\n" );
	is_deeply [ $config->global( 'a' ) ], [ undef ], 'global gives undef';
	is_deeply [ $config->get( '.', 'a' ) ], [ undef ], 'get gives undef';
	is_deeply [ $config->section( '.' ) ], [ undef ], 'section gives undef';
	is_deeply [ $config->sections ], [ 's' ], 'sections has only the named section';
	is_deeply $config->as_hash, { s => { a => 1 } }, 'nothing was added';
	};

subtest 'as_hash is plain' => sub {
	my $config = $class->read_string( $text );
	$config->section( $_ ) foreach '.', 'server', 'empty';
	my $hash = $config->as_hash;

	is_deeply $hash, $data, 'the data is right';
	ok ! blessed( $hash ), 'the hash isn\'t blessed';
	ok ! blessed( $hash->{$_} ), "$_ isn't blessed" foreach sort keys %$hash;
	};

subtest 'as_hash is a copy' => sub {
	my $config = $class->read_string( $text );
	my $section = $config->section( 'server' );
	my $hash = $config->as_hash;

	$hash->{server}{port} = 8080;
	$hash->{'.'}{name} = 'other';
	$hash->{new} = {};

	is $config->get( 'server', 'port' ), 80, 'a value in a section';
	is $section->get( 'port' ), 80, 'the same value from a section object';
	is $config->global( 'name' ), 'app', 'a global value';
	is_deeply $config->as_hash, $data, 'nothing changed';
	};

subtest 'subclasses' => sub {
	my $path = make_file( $text );
	open my $fh, '<', $path or die "Could not open '$path': $!";

	foreach my $row (
		[ 'read_string', MySubclass->read_string( $text ) ],
		[ 'read_file',   MySubclass->read_file( $path ) ],
		[ 'read_fh', MySubclass->read_fh( $fh ) ],
		) {
		my( $method, $config ) = @$row;
		isa_ok $config, 'MySubclass', "the object from $method";
		is $config->get( 'server', 'port' ), 80, "the object from $method gets values";
		}
	};

is_deeply \@warnings, [], 'there are no warnings';

done_testing();
