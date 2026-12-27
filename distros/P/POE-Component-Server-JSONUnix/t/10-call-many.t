use strict;
use warnings;
use Test::More;
use Config;
use File::Temp qw(tempdir);
use Socket qw(PF_UNIX SOCK_STREAM);
use Time::HiRes qw(sleep time);

BEGIN {
    unless ( eval { require POE; require JSON::MaybeXS; 1 } ) {
        plan skip_all => 'POE and JSON::MaybeXS are required for the call_many test';
    }
}

plan skip_all => 'Unix domain sockets are unavailable'
    unless eval { socket( my $s, PF_UNIX, SOCK_STREAM, 0 ) };

plan skip_all => 'fork is unavailable'
    unless $Config::Config{d_fork} || $^O =~ /\A(?:linux|.*bsd|darwin|solaris)\z/;

use IO::Socket::UNIX;
use POE;
use POE::Component::Server::JSONUnix;
use POE::Component::Server::JSONUnix::BlockingClient;

my $class = 'POE::Component::Server::JSONUnix::BlockingClient';
my $dir   = tempdir( 'jcmXXXXXX', TMPDIR => 1, CLEANUP => 1 );
my @children;

END {
    if (@children) {
        local $?;    # keep waitpid from clobbering the test's exit status
        kill 'KILL', @children;
        waitpid $_, 0 for @children;
    }
}

# Real servers, two in the one child.
sub fork_servers {
    my $pid = fork();
    die "fork failed: $!" unless defined $pid;
    if ($pid) {
        push @children, $pid;
        return;
    }
    @children = ();
    foreach my $name ( 'one', 'two' ) {
        POE::Component::Server::JSONUnix->spawn(
            socket_path => "$dir/$name",
            alias       => $name,
            commands    => {
                whoami => sub { my ( $s, $req ) = @_; return { name => $name, args => $req->{args} }; },
                fail   => sub { die "$name will not\n" },
            },
        );
    }
    $poe_kernel->run;
    exit 0;
} ## end sub fork_servers

# A server that hands each connection to the passed sub, after having read a
# request from it. The sub gets the connection and the id of the request.
sub fake_server {
    my ( $name, $answer ) = @_;
    my $listener = IO::Socket::UNIX->new( Type => SOCK_STREAM, Local => "$dir/$name", Listen => 5 )
        or die "listen: $!";
    my $pid = fork();
    die "fork failed: $!" unless defined $pid;
    if ($pid) {
        push @children, $pid;
        return;
    }
    @children = ();
    $SIG{PIPE} = 'IGNORE';
    while ( my $connection = $listener->accept ) {
        my $request = <$connection> // '';
        my ($id) = $request =~ /"id":(\d+)/ ? $1 : 0;    # none when hung up on
        $connection->autoflush(1);
        $answer->( $connection, $id, $request );
        close $connection;
    }
    exit 0;
} ## end sub fake_server

fork_servers();
fake_server( never => sub { sleep 60; } );
fake_server( closes => sub { } );
fake_server( junk   => sub { print { $_[0] } "not json\n"; sleep 60; } );
fake_server( array  => sub { print { $_[0] } "[1]\n"; sleep 60; } );
fake_server( bare   => sub { print { $_[0] } qq({"id":$_[1],"status":"ok"}\n); } );
fake_server( vague  => sub { print { $_[0] } qq({"id":$_[1]}\n); } );
fake_server( pieces => sub { print { $_[0] } qq({"id":$_[1],"sta); sleep 0.3; print { $_[0] } qq(tus":"ok","result":"whole"}\n); } );
fake_server( chatty => sub { print { $_[0] } qq(\n{"notice":1}\n{"id":99,"status":"ok"}\n{"id":$_[1],"status":"ok","result":"mine"}\n); } );
fake_server( slow_a => sub { sleep 0.8; print { $_[0] } qq({"id":$_[1],"status":"ok","result":"a"}\n); } );
fake_server( slow_b => sub { sleep 0.8; print { $_[0] } qq({"id":$_[1],"status":"ok","result":"b"}\n); } );
fake_server( length => sub { print { $_[0] } qq({"id":$_[1],"status":"ok","result":") . length( $_[2] ) . 'x' x 300000 . qq("}\n); } );
for ( 1 .. 100 ) {
    last if -S "$dir/one" && -S "$dir/two";
    sleep 0.1;
}

sub paths { return { map { $_ => "$dir/$_" } @_ }; }

# ---------------------------------------------------------------------------
# Real servers.
# ---------------------------------------------------------------------------

is_deeply(
    $class->call_many( socket_paths => paths( 'one', 'two' ), command => 'whoami', args => { n => 1 } ),
    { map { $_ => { id => 1, status => 'ok', result => { name => $_, args => { n => 1 } } } } 'one', 'two' },
    'each server is sent the request, with its args, and each answer is under its name'
);
is_deeply(
    $class->call_many( socket_paths => { a => "$dir/one", b => "$dir/one" }, cmd => 'whoami', timeout => 5 ),
    { map { $_ => { id => 1, status => 'ok', result => { name => 'one', args => undef } } } 'a', 'b' },
    'cmd is taken for command, and names are not tied to paths'
);
my $responses = $class->call_many( socket_paths => paths( 'one', 'two' ), command => 'fail', timeout => 5 );
is( $responses->{$_}{status}, 'error', "a error of $_ is one" ) for 'one', 'two';
like( $responses->{$_}{error}, qr/$_ will not/, 'with what it said' ) for 'one', 'two';
is_deeply( $class->call_many( socket_paths => {}, command => 'x' ), {}, 'none to ask gives none' );

# ---------------------------------------------------------------------------
# One not working out does not disturb the rest.
# ---------------------------------------------------------------------------

# A path too long for a socket is warned about by Socket.
my $started = time;
{
    local $SIG{__WARN__} = sub { };
    $responses = $class->call_many(
        socket_paths => {
            %{ paths(qw( one never closes junk array bare vague pieces chatty absent )) },
            long => "$dir/" . 'x' x 300,
            none => undef,
        },
        command => 'whoami',
        timeout => 1.5,
    );
}
my $took = time - $started;
is( $responses->{one}{status}, 'ok', 'a good one among bad ones answers' );
is( $responses->{never}{error}, 'request timed out', 'one that does not answer times out' );
like( $responses->{closes}{error}, qr/^(?:server closed connection|read error: |could not send request: )/, 'one that hangs up says so' );
is( $responses->{$_}{error}, 'undecodable or non-object response', "one that answers with $_ says so" ) for 'junk', 'array';
is_deeply( $responses->{bare}, { id => 1, status => 'ok' }, 'one with no result is still ok' );
is_deeply( $responses->{vague}, { id => 1, status => 'error', error => 'unknown error' }, 'one with neither a status nor a error is given both' );
is( $responses->{pieces}{result}, 'whole', 'a answer in pieces is put together' );
is( $responses->{chatty}{result}, 'mine',  'what is not the answer is passed over' );
like( $responses->{absent}{error}, qr/^cannot connect to '\Q$dir\E\/absent': \S/, 'one that is not there says so' );
like( $responses->{$_}{error}, qr/^cannot connect to '/, "as does one with a path that is $_" ) for 'long', 'none';
is( scalar( keys %{$responses} ), 12, 'and all are in what is returned' );
is( scalar( grep { $_->{status} eq 'error' && defined $_->{error} } values %{$responses} ), 8, 'each error having what it is' );
cmp_ok( $took, '>=', 1.4, 'the timeout is not cut short' );
cmp_ok( $took, '<',  3,   'nor run over' );

$started   = time;
$responses = $class->call_many( socket_paths => paths( 'slow_a', 'slow_b' ), command => 'x', timeout => 5 );
$took      = time - $started;
is_deeply( [ map { $responses->{$_}{result} } 'slow_a', 'slow_b' ], [ 'a', 'b' ], 'slow ones are waited for' );
cmp_ok( $took, '<', 1.5, 'at the same time' );

# more than fits in the socket either way
my $long = 'y' x 500_000;
$responses = $class->call_many( socket_paths => paths('length'), command => 'x', args => $long, timeout => 10 );
like( $responses->{length}{result}, qr/^5000[0-9]{2}x{300000}$/, 'a large request and response are sent and read in full' );

# ---------------------------------------------------------------------------
# A server too busy to accept, its queue of connections waiting full. What
# connect does then depends on the system, but it is not to hold up the rest.
# ---------------------------------------------------------------------------

my $busy = IO::Socket::UNIX->new( Type => SOCK_STREAM, Local => "$dir/busy", Listen => 1 ) or die "listen: $!";
my @waiting;
for ( 1 .. 50 ) {
    my $socket = IO::Socket::UNIX->new;
    $socket->socket( PF_UNIX, SOCK_STREAM, 0 ) && defined $socket->blocking(0) or die "socket: $!";
    connect( $socket, Socket::pack_sockaddr_un("$dir/busy") ) or last;
    push @waiting, $socket;
}
$started   = time;
$responses = $class->call_many( socket_paths => paths( 'busy', 'one' ), command => 'whoami', timeout => 1 );
is( $responses->{busy}{status}, 'error', 'one with a full queue is a error' );
is( $responses->{one}{status},  'ok',    'and one with out is not' );
cmp_ok( time - $started, '<', 2, 'with in the timeout' );

# ---------------------------------------------------------------------------
# The caller is left as it was.
# ---------------------------------------------------------------------------

{
    my $rang = 0;
    local $SIG{ALRM} = sub { $rang++; };
    local $SIG{PIPE} = 'DEFAULT';
    alarm 1;
    $responses = $class->call_many( socket_paths => paths( 'never', 'closes' ), command => 'x', timeout => 1.6 );
    is( $rang, 1, 'a alarm the caller had set still goes off' );
    is( $responses->{never}{error}, 'request timed out', 'and does not end the wait' );
    is( $SIG{PIPE}, 'DEFAULT', 'SIGPIPE is put back to what it was' );
}

# ---------------------------------------------------------------------------
# Usage errors.
# ---------------------------------------------------------------------------

ok( !eval { $class->call_many( command => 'x' ); 1 }, 'socket_paths is required' );
like( $@, qr/requires a 'socket_paths' argument/, 'and it says so' );
ok( !eval { $class->call_many( socket_paths => ["$dir/one"], command => 'x' ); 1 }, 'and has to be a hash ref' );
ok( !eval { $class->call_many( socket_paths => {} ); 1 }, 'as is command' );
like( $@, qr/requires a 'command' argument/, 'and it says so' );
$responses = $class->call_many( socket_paths => paths('one'), command => 'x', args => sub { } );
is( $responses->{one}{error}, 'request could not be serialised as JSON', 'args that can not be JSON are a error for each' );

done_testing;
