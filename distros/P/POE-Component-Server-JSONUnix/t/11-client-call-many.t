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
use POE::Component::Server::JSONUnix::Client;

my $class = 'POE::Component::Server::JSONUnix::Client';
my $dir   = tempdir( 'jcmXXXXXX', TMPDIR => 1, CLEANUP => 1 );
my @children;

# Before there are any children or sessions, only to keep POE from warning that
# it never was.
POE::Kernel->run;

END {
    if (@children) {
        local $?;    # keep waitpid from clobbering the test's exit status
        kill 'KILL', @children;
        waitpid $_, 0 for @children;
    }
}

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

# The ones that say no more stay till the client hangs up, so they can then be
# asked again.
fake_server( never  => sub { my $hung_up = readline( $_[0] ); } );
fake_server( closes => sub { } );
fake_server( junk   => sub { print { $_[0] } "not json\n"; my $hung_up = readline( $_[0] ); } );
fake_server( array  => sub { print { $_[0] } "[1]\n"; my $hung_up = readline( $_[0] ); } );
fake_server( bare   => sub { print { $_[0] } qq({"id":$_[1],"status":"ok"}\n); } );
fake_server( vague  => sub { print { $_[0] } qq({"id":$_[1]}\n); } );
fake_server( chatty => sub { print { $_[0] } qq(\n{"notice":1}\n{"id":99,"status":"ok"}\n{"id":$_[1],"status":"ok","result":"mine"}\n{"id":$_[1],"status":"ok","result":"again"}\n); } );
fake_server( slow_a => sub { sleep 0.8; print { $_[0] } qq({"id":$_[1],"status":"ok","result":"a"}\n); } );
fake_server( slow_b => sub { sleep 0.8; print { $_[0] } qq({"id":$_[1],"status":"ok","result":"b"}\n); } );
fake_server( length => sub { print { $_[0] } qq({"id":$_[1],"status":"ok","result":") . length( $_[2] ) . 'x' x 300000 . qq("}\n); } );

sub paths { return { map { $_ => "$dir/$_" } @_ }; }

# Runs the passed subs one after the other, each in a session and handed a
# callback to give to call_many. Returns for each what the callback got and how
# long it took, a session counting along the way to show the loop is not held up.
my ( @warnings, $ticks );
# less what POE says of the fake servers being children that are still running
$SIG{__WARN__} = sub { push @warnings, $_[0] unless $_[0] =~ /^===/; };

sub run_many {
    my (%args) = @_;
    my ( @got, $returned, $took );
    my $started = time;
    $ticks = 0;
    POE::Session->create(
        inline_states => {
            _start => sub {
                $class->call_many( callback => sub { push @got, [@_]; $took = time - $started; $_[0] }, %args );
                $returned = scalar @got;
                $_[KERNEL]->delay( tick => 0.1 );
            },
            tick => sub { $ticks++; $_[KERNEL]->delay( tick => 0.1 ) if !@got && $ticks < 200; },
        }
    );
    POE::Kernel->run;
    is( $returned,     0, 'nothing is delivered till call_many has returned' );
    is( scalar(@got),  1, 'and it is the once' );
    return ( $got[0][0], $took, $got[0][1] );
} ## end sub run_many

# ---------------------------------------------------------------------------
# Real servers, in this very process, as nothing here blocks.
# ---------------------------------------------------------------------------

{
    my @got;
    POE::Session->create(
        inline_states => {
            _start => sub {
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
                $_[KERNEL]->yield('ask');
            },
            ask => sub {
                # more than one at a time, by event and by callback
                $class->call_many( socket_paths => paths( 'one', 'two' ), command => 'whoami', args => { n => 1 }, event => 'answers', context => 'first' );
                $class->call_many( socket_paths => { a => "$dir/one", b => "$dir/one" }, cmd => 'whoami', event => 'answers', context => 'second' );
                my $session_id = $_[SESSION]->ID;
                $class->call_many( socket_paths => paths( 'one', 'two' ), command => 'fail', timeout => 5, context => 'third', callback => sub { $poe_kernel->post( $session_id, 'answers', @_ ); } );
            },
            answers => sub {
                push @got, [ $_[ARG1], $_[ARG0] ];
                if ( @got == 3 ) {
                    $_[KERNEL]->post( $_, 'shutdown' ) for 'one', 'two';
                }
            },
        }
    );
    POE::Kernel->run;
    my %by_context = map { @{$_} } @got;
    is( scalar(@got), 3, 'each of those going at once is delivered the once' );
    is_deeply(
        $by_context{first},
        { map { $_ => { id => 1, status => 'ok', result => { name => $_, args => { n => 1 } } } } 'one', 'two' },
        'each server is sent the request, with its args, and each answer is under its name'
    );
    is_deeply(
        $by_context{second},
        { map { $_ => { id => 1, status => 'ok', result => { name => 'one', args => undef } } } 'a', 'b' },
        'cmd is taken for command, and names are not tied to paths'
    );
    is( $by_context{third}{$_}{status}, 'error', "a error of $_ is one" ) for 'one', 'two';
    like( $by_context{third}{$_}{error}, qr/$_ will not/, 'with what it said' ) for 'one', 'two';
}

# ---------------------------------------------------------------------------
# One not working out does not disturb the rest.
# ---------------------------------------------------------------------------

{
    local $SIG{PIPE} = 'DEFAULT';
    my ( $responses, $took, $context ) = run_many(
        socket_paths => { %{ paths(qw( never closes junk array bare vague chatty absent )) }, none => undef },
        command      => 'x',
        timeout      => 1.5,
        context      => 'mine',
    );
    is( $context, 'mine', 'the context comes with it' );
    is( $responses->{never}{error}, 'request timed out', 'one that does not answer times out' );
    like( $responses->{closes}{error}, qr/^(?:server closed connection|(?:read|write) error: )/, 'one that hangs up says so' );
    is( $responses->{$_}{error}, 'undecodable or non-object response', "one that answers with $_ says so" ) for 'junk', 'array';
    is_deeply( $responses->{bare}, { id => 1, status => 'ok' }, 'one with no result is still ok' );
    is_deeply( $responses->{vague}, { id => 1, status => 'error', error => 'unknown error' }, 'one with neither a status nor a error is given both' );
    is( $responses->{chatty}{result}, 'mine', 'what is not the answer is passed over' );
    like( $responses->{absent}{error}, qr/^connect failed during /, 'one that is not there says so' );
    is( $responses->{none}{error}, 'no socket path', 'as does one with no path' );
    is( scalar( keys %{$responses} ), 9, 'and all are in what is delivered' );
    is( scalar( grep { $_->{id} != 1 } values %{$responses} ), 0, 'each with a id' );
    cmp_ok( $took, '>=', 1.4, 'the timeout is not cut short' );
    cmp_ok( $took, '<',  3,   'nor run over' );
    cmp_ok( $ticks, '>', 5, 'and the loop is not held up by it' );
}

{
    my ( $responses, $took ) = run_many( socket_paths => paths( 'slow_a', 'slow_b' ), command => 'x', timeout => 30 );
    is_deeply( [ map { $responses->{$_}{result} } 'slow_a', 'slow_b' ], [ 'a', 'b' ], 'slow ones are waited for' );
    cmp_ok( $took, '<', 1.5, 'at the same time, and the timeout does not keep the kernel running' );

    ( $responses, $took ) = run_many( socket_paths => paths('junk'), command => 'x' );
    is( $responses->{junk}{error}, 'undecodable or non-object response', 'one that answers with junk is not waited on with no timeout' );

    ($responses) = run_many( socket_paths => {}, command => 'x', timeout => 30 );
    is_deeply( $responses, {}, 'none to ask gives none' );

    ($responses) = run_many( socket_paths => paths('length'), command => 'x', args => 'y' x 500_000, timeout => 10 );
    like( $responses->{length}{result}, qr/^5000[0-9]{2}x{300000}$/, 'a large request and response are sent and read in full' );

    ($responses) = run_many( socket_paths => paths('bare'), command => 'x', args => sub { } );
    is( $responses->{bare}{error}, 'request could not be serialised as JSON', 'args that can not be JSON are a error for each' );
}
is_deeply( \@warnings, [], 'and none of it warns' );

# ---------------------------------------------------------------------------
# A client on its own is as it was with junk, warning and waiting.
# ---------------------------------------------------------------------------

{
    my $response;
    my $client = $class->spawn( socket_path => "$dir/array" );
    $client->call( command => 'x', timeout => 0.5, callback => sub { $response = $_[0]; $client->shutdown; } );
    POE::Kernel->run;
    is( $response->{error}, 'request timed out', 'call still waits on past what it can not decode' );
    is( scalar( grep { /^unparsable line from server: \[1\]/ } @warnings ), 1, 'and warns of it' );
}

# ---------------------------------------------------------------------------
# Usage errors.
# ---------------------------------------------------------------------------

ok( !eval { $class->call_many( command => 'x' ); 1 }, 'socket_paths is required' );
like( $@, qr/requires a 'socket_paths' argument/, 'and it says so' );
ok( !eval { $class->call_many( socket_paths => ["$dir/bare"], command => 'x' ); 1 }, 'and has to be a hash ref' );
ok( !eval { $class->call_many( socket_paths => {} ); 1 }, 'as is command' );
like( $@, qr/requires a 'command' argument/, 'and it says so' );
ok( !eval { $class->call_many( socket_paths => {}, command => 'x', callback => 'x' ); 1 }, 'a callback has to be a code ref' );
POE::Kernel->run;

done_testing;
