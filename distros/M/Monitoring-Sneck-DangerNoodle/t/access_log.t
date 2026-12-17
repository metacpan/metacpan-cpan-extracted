#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use POSIX      ();
use Mojolicious::Lite;
use Test::Mojo;
use Monitoring::Sneck::DangerNoodle::Web::AccessLog;

my $dir = tempdir( CLEANUP => 1 );

ok( !eval { plugin 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => '' }; 1 }, 'dir required' );

app->log->level('fatal');
plugin 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => $dir };
get '/plain' => sub { $_[0]->render( text => 'hello' ) };
post '/authed' => sub {
	my ($c) = @_;
	$c->stash( full_name => 'www:web:web-01' );
	$c->render( json => { ok => 1 } );
};
websocket '/ws' => sub {
	my ($c) = @_;
	$c->stash( full_name => 'www:web:web-02' );
	$c->on( message => sub { $_[0]->send('pong') } );
};

# Lets pending writes and closes happen.
sub settle {
	Mojo::IOLoop->timer( 0.2 => sub { Mojo::IOLoop->stop } );
	Mojo::IOLoop->start;
}

my $t = Test::Mojo->new;
$t->get_ok( '/plain?x=1' => { Referer => 'http://example.org/', 'User-Agent' => qq{bad "agent" \\ \x{e9}} } )
	->status_is(200);
$t->post_ok('/authed')->status_is(200);
$t->get_ok('/nope')->status_is(404);
$t->websocket_ok('/ws')->send_ok('ping')->message_ok;
settle();

my $file = Monitoring::Sneck::DangerNoodle::Web::AccessLog::file_name(time);
like( $file, qr/\Aaccess\.log-[0-9]{4}-[0-9]{2}-[0-9]{2}\z/, 'file name' );
open( my $fh, '<', "$dir/$file" ) or die $OS_ERROR;
my @lines = <$fh>;
close($fh);
is( scalar(@lines), 4, 'a line per request, the WebSocket logged when upgraded' );

my $stamp = qr{\[[0-9]{2}/[A-Z][a-z]{2}/[0-9]{4}:[0-9]{2}:[0-9]{2}:[0-9]{2} [-+][0-9]{4}\]};
like(
	$lines[0],
	qr{\A127\.0\.0\.1 - - $stamp "GET /plain\?x=1 HTTP/1\.1" 200 5 "http://example\.org/" "bad \\"agent\\" \\\\ \\xe9"\n\z},
	'combined format, escaped'
);
like(
	$lines[1],
	qr{\A127\.0\.0\.1 - www:web:web-01 $stamp "POST /authed HTTP/1\.1" 200 8 "-" "Mojolicious \(Perl\)"\n\z},
	'authenticated user'
);
like( $lines[2], qr{"GET /nope HTTP/1\.1" 404 [0-9]+ },                   'unrouted' );
like( $lines[3], qr{ - www:web:web-02 $stamp "GET /ws HTTP/1\.1" 101 - }, 'WebSocket' );
$t->finish_ok;
settle();

# Behind a reverse proxy. Each Test::Mojo gets its own server, which reads
# the environment when made.
sub last_host {
	open( my $log_fh, '<', "$dir/$file" ) or die $OS_ERROR;
	my @all = <$log_fh>;
	close($log_fh);
	return ( split( / /, $all[-1] ) )[0];
}
my %forwarded = ( 'X-Forwarded-For' => '198.51.100.7, 192.0.2.9' );
{
	local $ENV{MOJO_TRUSTED_PROXIES} = '127.0.0.1,192.0.2.0/24';
	Test::Mojo->new->get_ok( '/plain' => \%forwarded )->status_is(200);
	is( last_host(), '198.51.100.7', 'MOJO_TRUSTED_PROXIES skips trusted hops' );
}
{
	local $ENV{MOJO_TRUSTED_PROXIES} = '10.0.0.0/8';
	Test::Mojo->new->get_ok( '/plain' => \%forwarded )->status_is(200);
	is( last_host(), '127.0.0.1', 'X-Forwarded-For ignored from a untrusted address' );
}
{
	local $ENV{MOJO_REVERSE_PROXY} = 1;
	Test::Mojo->new->get_ok( '/plain' => \%forwarded )->status_is(200);
	is( last_host(), '192.0.2.9', 'MOJO_REVERSE_PROXY takes the last entry from anyone' );
}
Test::Mojo->new->get_ok( '/plain' => \%forwarded )->status_is(200);
is( last_host(), '127.0.0.1', 'X-Forwarded-For ignored by default' );

# pruning, counting back from noon on 2026-03-10
my $prune_dir = tempdir( CLEANUP => 1 );
my $noon      = POSIX::mktime( 0, 0, 12, 10, 2, 126 );
foreach my $name (
	qw(access.log-2026-03-10 access.log-2026-03-08 access.log-2026-03-07 access.log-2025-12-31 access.log-junk other.log-2020-01-01)
	)
{
	open( my $touch, '>', "$prune_dir/$name" ) or die $OS_ERROR;
	close($touch);
}
is( Monitoring::Sneck::DangerNoodle::Web::AccessLog::prune( $prune_dir, 0, $noon ), 0, 'keep 0 removes nothing' );
is( Monitoring::Sneck::DangerNoodle::Web::AccessLog::prune( $prune_dir, 3, $noon ), 2, 'old files removed' );
opendir( my $prune_dh, $prune_dir ) or die $OS_ERROR;
is_deeply(
	[ sort grep { !/\A\.\.?\z/ } readdir($prune_dh) ],
	[qw(access.log-2026-03-08 access.log-2026-03-10 access.log-junk other.log-2020-01-01)],
	'kept the last 3 days and anything not named like a log'
);
closedir($prune_dh);

# and when a worker opens a file
my $old_file = 'access.log-' . POSIX::strftime( '%Y-%m-%d', localtime( time - 10 * 86400 ) );
open( my $touch, '>', "$dir/$old_file" ) or die $OS_ERROR;
close($touch);
my $keeper = Mojolicious->new;
$keeper->log->level('fatal');
$keeper->plugin( 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => $dir, keep => 5 } );
$keeper->routes->get( '/' => sub { $_[0]->render( text => 'ok' ) } );
Test::Mojo->new($keeper)->get_ok('/')->status_is(200);
ok( !-e "$dir/$old_file", 'pruned on opening a new file' );
ok( -e "$dir/$file",      'current file kept' );
my $bad_keep
	= eval { $keeper->plugin( 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => $dir, keep => 'x' } ) };
like( $EVAL_ERROR, qr/"keep" must be a number of days/, 'keep must be a number' );

# A unwritable dir warns, without breaking requests.
my $broken = Mojolicious->new;
my @warnings;
$broken->log->level('warn')->unsubscribe('message');
$broken->log->on( message => sub { push( @warnings, $_[2] ) if $_[1] eq 'warn' } );
$broken->plugin( 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => "$dir/missing" } );
$broken->routes->get( '/' => sub { $_[0]->render( text => 'ok' ) } );
Test::Mojo->new($broken)->get_ok('/')->status_is(200)->content_is('ok');
like( $warnings[0] // '', qr/can not open the access log/, 'warns when it can not open the log' );

done_testing;
