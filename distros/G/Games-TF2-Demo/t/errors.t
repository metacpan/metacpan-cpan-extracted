use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use Object::Pad 0.800;
use TestDemos qw(made_up_header process_6v6_demo read_bytes);

subtest 'a file shorter than a demo header' => sub {
	my $error = dies { Games::TF2::Demo->new( data => substr( made_up_header(), 0, 100 ) ) };
	isa_ok( $error, [ 'Games::TF2::Demo::Error::Truncated', 'Games::TF2::Demo::Error', 'Exception::Class::Base' ], 'the error' );
	is( $error->kind,    'truncated',                       'its kind' );
	is( $error->message, 'file shorter than a demo header', 'the message of libtfdemo' );
};

subtest 'kinds by class' => sub {
	is(
		[ map { "Games::TF2::Demo::Error::$_"->new( message => '' )->kind } qw(IO Truncated Malformed Unsupported State Argument Internal Network Timeout Rejected) ],
		[qw(io truncated malformed unsupported state argument internal network timeout rejected)]
	);
};

subtest 'a demo cut in the middle of a frame' => sub {
	my $demo  = Games::TF2::Demo->new( data => substr( read_bytes( process_6v6_demo() ), 0, 2_000_000 ) );
	my $quiet = TestDemos::Quiet->new;
	my $error = dies { $demo->run($quiet) };
	isa_ok( $error, ['Games::TF2::Demo::Error::Truncated'], 'run throws' );
	like( $error->message, qr/\Aframe of \d+ bytes with \d+ left in the file\z/, 'what was cut' );
	my $again = dies { $demo->step($quiet) };
	isa_ok( $again, ['Games::TF2::Demo::Error::State'], 'a step after the failure' );
	like( $again->message, qr/\Athe parse failed before/, 'says so' );
};

class Reentrant :does(Games::TF2::Demo::Handler) {
	field $demo  :param;
	field $error :reader;

	method on_tick ($tick) {
		$error //= Test2::V0::dies { $demo->step($self) };
	}
}

subtest 'a handler cannot step' => sub {
	my $demo    = Games::TF2::Demo->new( file => process_6v6_demo(), entities => 0 );
	my $handler = Reentrant->new( demo => $demo );
	$demo->step($handler) until defined $handler->error;
	isa_ok( $handler->error, ['Games::TF2::Demo::Error::State'], 'step from a handler' );
};

done_testing;
