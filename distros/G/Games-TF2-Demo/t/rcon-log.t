use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use utf8;
use Test2::V0;

use lib 't/lib';
use Games::TF2::Server::Rcon;
use Encode ();
use Games::TF2::Server::Rcon::LogLine;
use Time::HiRes qw(sleep);

subtest 'log datagrams' => sub {
	my $line = Games::TF2::Server::Rcon::LogLine->parse( "\xFF\xFF\xFF\xFFRL 12/04/2026 - 10:11:12: " . Encode::encode( "UTF-8", "\"Dave<3>\" say \"Grüße\"" ) . "\n\0" );
	is( [ $line->date, $line->time, $line->text ], [ '12/04/2026', '10:11:12', '"Dave<3>" say "Grüße"' ], 'a line' );
	my $secret = Games::TF2::Server::Rcon::LogLine->parse("\xFF\xFF\xFF\xFFS1234L 12/04/2026 - 10:11:12: x\n\0");
	is( $secret->text,                                    'x',   'a line with sv_logsecret' );
	is( Games::TF2::Server::Rcon::LogLine->parse('junk'), undef, 'anything else' );
};

subtest 'the listener on a server' => sub {
	skip_all('the fake RCON server needs a real fork') if $^O eq 'MSWin32';
	require FakeRcon;

	my $server = FakeRcon->new;
	my $rcon   = Games::TF2::Server::Rcon->new( port => $server->port, password => 'secret', timeout => 2 );

	like( dies { $rcon->listen_log( bogus => 1 ) }->message, qr/listen_log does not take bogus/, 'an unknown argument' );

	my $log = $rcon->listen_log( address => '127.0.0.1' );
	ok( $log->port, 'a free port' );
	like( $rcon->run('commands'), qr/^log on\nlogaddress_add 127\.0\.0\.1:${\ $log->port }$/m, 'the log is turned on and the address added' );

	$rcon->run('emit first');
	$rcon->run('emit second');
	my $first = $log->next_line(2);
	is( [ $first->date, $first->time, $first->text ], [ '12/04/2026', '10:11:12', 'first' ], 'next_line' );
	is( [ map { $_->text } $log->lines ],             ['second'],                            'lines' );
	is( $log->next_line(0.2),                         undef,                                 'no line within the seconds' );

	is( $rcon->run('close_after'), "bye\n", 'the server closes the connection' );

	# The close may reach the client after the answer: wait for it.
	sleep 0.5;
	$rcon->run('emit after reconnect');
	is( $log->next_line(2)->text, 'after reconnect', 'the listener registered again after the reconnect' );

	my $port = $log->port;
	undef $log;
	like( $rcon->run('commands'), qr/^logaddress_del 127\.0\.0\.1:$port$/m, 'a listener that goes away removes its address' );
};

done_testing;
