#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use MIME::Base64 qw(decode_base64);

BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }
use Mojolicious::Lite;
use Mojo::UserAgent;
use System::Tasks;
use Monitoring::Sneck::DangerNoodle::Agent::Stream;

# A endpoint that keeps what it gets, drops the first connection after the
# first chunk to test resuming, and refuses or stops when told to. With
# %keys set, only those API keys are taken.
my %got = ( stdout => '', stderr => '', combined => '' );
my ( $connections, $closed, $refuse, $send_stop, %seen_headers, %keys, @keys_tried ) = ( 0, 0 );
app->log->level('fatal');
websocket '/stream' => sub {
	my ($c) = @_;
	if ($refuse) {
		return $c->render( status => 403, json => { error => 'no' } );
	}
	my $key = $c->req->headers->header('X-DangerNoodle-API-Key');
	push( @keys_tried, $key );
	if ( %keys && ( !defined($key) || !$keys{$key} ) ) {
		return $c->render( status => 401, json => { error => 'bad key' } );
	}
	$connections++;
	my $connection = $connections;
	%seen_headers = %{ $c->req->headers->to_hash };
	$c->on( finish => sub { $closed++ } );
	$c->on(
		json => sub {
			my ( $ws, $message ) = @_;
			if ($send_stop) {
				$ws->send( { json => { stop => 'told to' } } );
				return $ws->tx->finish(1000);
			}
			my $stream = $message->{stream};
			if ( $message->{offset} != length( $got{$stream} ) ) {
				return $ws->send( { json => { have => { map { $_ => length( $got{$_} ) } keys(%got) } } } );
			}
			$got{$stream} .= decode_base64( $message->{data} );
			$ws->tx->finish(1001) if $connection == 1;
		}
	);
	$c->send( { json => { have => { map { $_ => length( $got{$_} ) } keys(%got) } } } );
}; ## end '/stream' => sub

my $ua = Mojo::UserAgent->new;
$ua->server->app(app);
( my $url = $ua->server->nb_url->to_string ) =~ s/\Ahttp/ws/;
$url =~ s/\/?\z/\/stream/;

my $base   = tempdir( CLEANUP => 1 );
my $runner = System::Tasks->new( tmp_dir => "$base/tmp" );

my $output_dir = "$base/out";
my $stream     = Monitoring::Sneck::DangerNoodle::Agent::Stream->new(
	ua         => $ua,
	url        => $url,
	headers    => { 'X-DangerNoodle-Name' => 'www:web:web-01' },
	output_dir => $output_dir,
	interval   => 0.1,
	retry      => 0.2,
);
$stream->start;
my $result = $runner->run(
	task => {
		id          => 1,
		job_type    => 'shell',
		job_details => { run => 'echo one; sleep 1; echo two >&2; sleep 1; echo three; sleep 1' },
		run_timeout => 30,
	},
	output_dir => $output_dir,
);
is( $result->{state}, 'ok', 'task ran' );

# Let it catch up before stopping, as stopping does not wait.
my $wait = Mojo::IOLoop->timer( 2 => sub { Mojo::IOLoop->stop } );
Mojo::IOLoop->start;
my $stopped = $stream->stop;

is( $got{stdout},   "one\nthree\n",      'stdout streamed' );
is( $got{stderr},   "two\n",             'stderr streamed' );
is( $got{combined}, "one\ntwo\nthree\n", 'combined streamed' );
ok( $connections >= 2, 'reconnected after the connection dropped' );
is( $seen_headers{'X-DangerNoodle-Name'}, 'www:web:web-01', 'headers sent' );
ok( !defined( $stopped->{gave_up} ), 'did not give up' );
ok( $stopped->{sent} >= 22,          'bytes sent, counting resends' );

# refused
$refuse = 1;
my $refused = Monitoring::Sneck::DangerNoodle::Agent::Stream->new( ua => $ua, url => $url, output_dir => $output_dir );
$refused->start;
$wait = Mojo::IOLoop->timer( 1 => sub { Mojo::IOLoop->stop } );
Mojo::IOLoop->start;
like( $refused->stop->{gave_up}, qr/refused with 403/, 'gives up when refused' );

# told to stop
( $refuse, $send_stop ) = ( 0, 1 );
%got = ( stdout => '', stderr => '', combined => '' );
my $told = Monitoring::Sneck::DangerNoodle::Agent::Stream->new(
	ua         => $ua,
	url        => $url,
	output_dir => $output_dir,
	interval   => 0.1,
	retry      => 0.2
);
$told->start;
$wait = Mojo::IOLoop->timer( 1 => sub { Mojo::IOLoop->stop } );
Mojo::IOLoop->start;
like( $told->stop->{gave_up}, qr/endpoint said stop: told to/, 'gives up when told to stop' );

# the API keys, the next tried on a 401
$send_stop = 0;
%keys      = ( old => 1 );
my $run_with_keys = sub {
	my (@api_keys) = @_;
	@keys_tried = ();
	my $keyed = Monitoring::Sneck::DangerNoodle::Agent::Stream->new(
		ua         => $ua,
		url        => $url,
		api_keys   => \@api_keys,
		output_dir => $output_dir,
		interval   => 0.1,
		retry      => 0.2
	);
	$keyed->start;
	$wait = Mojo::IOLoop->timer( 1 => sub { Mojo::IOLoop->stop } );
	Mojo::IOLoop->start;
	return $keyed->stop;
}; ## end $run_with_keys = sub
my $keyed = $run_with_keys->( 'new', 'old' );
ok( !defined( $keyed->{gave_up} ), 'the new key not taken yet, the old one is' );
is_deeply( [ @keys_tried[ 0, 1 ] ], [ 'new', 'old' ], 'tried in order' );
ok( ( grep { $_ eq 'old' } @keys_tried ) == scalar(@keys_tried) - 1, 'and the old one kept for reconnects' );
%keys  = ( new => 1 );
$keyed = $run_with_keys->( 'new', 'old' );
ok( !defined( $keyed->{gave_up} ), 'the new key taken' );
is( $keys_tried[0], 'new', 'first' );
ok( !( grep { $_ eq 'old' } @keys_tried ), 'the old one never tried' );
%keys  = ( other => 1 );
$keyed = $run_with_keys->( 'new', 'old' );
like( $keyed->{gave_up}, qr/refused with 401/, 'neither taken, gives up' );
is_deeply( \@keys_tried, [ 'new', 'old' ], 'once each tried' );
%keys = ();

# stopped before the connection is made, it is closed rather than left open
( $connections, $closed ) = ( 0, 0 );
my $early = Monitoring::Sneck::DangerNoodle::Agent::Stream->new( ua => $ua, url => $url, output_dir => $output_dir );
$early->start;
$early->stop;
$wait = Mojo::IOLoop->timer( 0.5 => sub { Mojo::IOLoop->stop } );
Mojo::IOLoop->start;
is( $connections, 1,            'the connection was made' );
is( $closed,      $connections, 'and closed' );

done_testing;
