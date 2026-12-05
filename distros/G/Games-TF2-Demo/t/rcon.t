use v5.26;
use warnings;
use feature 'signatures';

use utf8;
use Test2::V0;

# Test2::V0 turns every warning on again.
no warnings 'experimental::signatures';

use lib 't/lib';
use Games::TF2::Server::Rcon;
use Time::HiRes qw(sleep);

skip_all('the fake RCON server needs a real fork') if $^O eq 'MSWin32';

require FakeRcon;

# The server closes the connection after its last answer, which may reach
# the client after a run returned: a run before would still use it.
sub wait_for_close () {
	sleep 0.5;
	return;
}

sub error_of ($code) {
	my $error = dies { $code->() };
	return $error;
}

my $server = FakeRcon->new(
	packet_size => 5,
	answers     => { 'say hi'  => '',  'sm version' => "SourceMod Version: 1.12\n", umlauts => "Grüße – ÄÖÜ\n" },
	cvars       => { sv_cheats => '0', hostname     => 'Test Server' },
);
my %connection = ( port => $server->port, password => 'secret', timeout => 2 );
my $rcon       = Games::TF2::Server::Rcon->new(%connection);

subtest 'arguments' => sub {
	my %cases = (
		'an unknown argument' => [ { %connection, bogus => 1 },         qr/new does not take bogus/ ],
		'no password'         => [ { port => $server->port },           qr/needs the password/ ],
		'a port out of range' => [ { %connection, port => 70000 },      qr/port must be/ ],
		'a timeout of 0'      => [ { %connection, timeout => 0 },       qr/timeout must be/ ],
		'a NUL in a password' => [ { %connection, password => "a\0b" }, qr/must not contain a NUL/ ],
	);
	foreach my $case ( sort keys %cases ) {
		my ( $arguments, $message ) = $cases{$case}->@*;
		my $error = error_of( sub { Games::TF2::Server::Rcon->new( $arguments->%* ) } );
		isa_ok( $error, ['Games::TF2::Demo::Error::Argument'], $case );
		like( $error->message, $message, "$case: the message" );
	}
	my $error = error_of( sub { $rcon->run( 'x' x 4097 ) } );
	isa_ok( $error, ['Games::TF2::Demo::Error::Argument'], 'a command over 4096 bytes' );
	like( error_of( sub { $rcon->run( 'status', bogus => 1 ) } )->message, qr/run does not take bogus/, 'an unknown option of run' );
};

subtest 'login' => sub {
	my $error = error_of( sub { Games::TF2::Server::Rcon->new( %connection, password => 'wrong' ) } );
	isa_ok( $error, ['Games::TF2::Demo::Error::Rejected'], 'a wrong password' );
	is( $rcon->local_address, '127.0.0.1', 'local_address' );
};

subtest 'run' => sub {
	is( $rcon->run('sm version'), "SourceMod Version: 1.12\n",  'an answer over several packets' );
	is( $rcon->run('say hi'),     '',                           'an empty answer' );
	is( $rcon->run('umlauts'),    "Grüße – ÄÖÜ\n",              'UTF-8 cut between packets is decoded whole' );
	is( $rcon->run('nope'),       qq{Unknown command "nope"\n}, 'an unknown command' );
};

subtest 'cvars' => sub {
	is( $rcon->cvar('hostname'), 'Test Server', 'cvar' );
	isa_ok( error_of( sub { $rcon->cvar('no_such_cvar') } ),            ['Games::TF2::Demo::Error::Argument'], 'an unknown cvar' );
	isa_ok( error_of( sub { $rcon->cvar('a;b') } ),                     ['Games::TF2::Demo::Error::Argument'], 'a name with a semicolon' );
	isa_ok( error_of( sub { $rcon->set_cvars( sv_cheats => 'a"b' ) } ), ['Games::TF2::Demo::Error::Argument'], 'a value with a quote' );
	my %before = $rcon->set_cvars( sv_cheats => '1', hostname => 'Other' );
	is( \%before,                 { sv_cheats => '0', hostname => 'Test Server' }, 'set_cvars returns the values before' );
	is( $rcon->cvar('sv_cheats'), '1',                                             'the value is set' );
	$rcon->set_cvars(%before);
	is( $rcon->cvar('hostname'), 'Test Server', 'set_cvars takes the old values back' );
};

subtest 'reconnect' => sub {
	my $connections = $rcon->run('connections');
	is( $rcon->run('close_after'), "bye\n", 'the server answers, then closes the connection' );
	wait_for_close();
	is( $rcon->run('connections'), $connections + 1 . "\n", 'the next run connects again' );

	isa_ok( error_of( sub { $rcon->run('close') } ), ['Games::TF2::Demo::Error::Network'], 'a connection lost during a command' );
	is( $rcon->run('connections'), $connections + 2 . "\n", 'the run after it connects again' );

	$rcon->disconnect;
	isa_ok( error_of( sub { $rcon->local_address } ), ['Games::TF2::Demo::Error::State'], 'local_address without a connection' );
	is( $rcon->run('connections'), $connections + 3 . "\n", 'a run after disconnect connects again' );
};

subtest 'timeouts' => sub {
	isa_ok( error_of( sub { $rcon->run( 'sleep 1', deadline => 0.3 ) } ), ['Games::TF2::Demo::Error::Timeout'], 'a deadline' );
	isa_ok( error_of( sub { $rcon->run('sleep 3') } ),                    ['Games::TF2::Demo::Error::Timeout'], 'the silence timeout' );
	like( $rcon->run('commands'), qr/^sleep 3$/m, 'the connection is new and works' );
};

subtest 'wait_for_server' => sub {
	my $waited = Games::TF2::Server::Rcon->wait_for_server( %connection, seconds => 5 );
	isa_ok( $waited,                                                                                                         ['Games::TF2::Server::Rcon'],          'a reachable server at once' );
	isa_ok( error_of( sub { Games::TF2::Server::Rcon->wait_for_server( %connection, password => 'wrong', seconds => 5 ) } ), ['Games::TF2::Demo::Error::Rejected'], 'a wrong password ends the wait' );

	my $gone = FakeRcon->new;
	my $port = $gone->port;
	$gone->stop;
	my $start = time;
	isa_ok( error_of( sub { Games::TF2::Server::Rcon->wait_for_server( port => $port, password => 'secret', seconds => 1.5 ) } ), ['Games::TF2::Demo::Error::Network'], 'a server that never comes' );
	cmp_ok( time - $start, '>=', 1, 'it was retried until the seconds passed' );
};

done_testing;
