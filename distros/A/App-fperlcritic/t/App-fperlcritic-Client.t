#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Client.t - the client against a fake server

=head1 DESCRIPTION

The fake server listens on a Unix socket in a temporary directory, takes one
connection, reads one request as L<App::fperlcritic::Server/THE PROTOCOL>
says, keeps the request in a file for the test to read, and sends the answer
that the test gives it.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use Cpanel::JSON::XS    ();
use Encode              ();
use File::Slurper       ();
use File::Slurper::Temp ();
use File::Temp          ();
use IO::Socket::UNIX    ();
use POSIX               ();

use App::fperlcritic::Client;

my $dir = File::Temp->newdir;

# How long a fake server waits for a connection, so that a client that never
# comes fails the test rather than hanging it.
my $ACCEPT_WAIT = 10;

# Start a fake server that answers one connection for each answer, with the
# line, or with nothing when the answer is undef.  Returns the path of its
# socket and its pid.
sub fake_server {
    my (@answers) = @_;
    my $path = "$dir/fake.sock";
    unlink $path;
    my $listen = IO::Socket::UNIX->new( Local => $path, Listen => 1, Timeout => $ACCEPT_WAIT ) or die "Cannot listen on $path: $!";    ## no critic (InputOutput::RequireBriefIOOpen) -- open across the fork, for the fake server
    my $pid    = fork // die "fork: $!";
    if ( !$pid ) {
        foreach my $answer (@answers) {
            my $client = $listen->accept or POSIX::_exit(2);
            my $line   = $client->getline;
            my $header = Cpanel::JSON::XS->new->decode($line);
            $client->read( my $source, $header->{bytes} ) if $header->{bytes};
            File::Slurper::Temp::write_binary( "$dir/request.json", Cpanel::JSON::XS->new->canonical->encode( { header => $header, source => $source // q{} } ) );
            $client->syswrite("$answer\n") if defined $answer;
        }
        POSIX::_exit(0);
    }
    $listen->close;
    return ( $path, $pid );
}

my $request = sub { return Cpanel::JSON::XS->new->decode( File::Slurper::read_binary("$dir/request.json") ) };

subtest default_socket => sub {
    local $ENV{XDG_RUNTIME_DIR} = '/bogus/run';
    is( App::fperlcritic::Client->default_socket, '/bogus/run/fperlcritic.sock', 'the socket is in XDG_RUNTIME_DIR' );
    local $ENV{XDG_RUNTIME_DIR} = undef;
    is( App::fperlcritic::Client->default_socket, undef, 'and there is none without it' );
};

subtest new => sub {
    local $ENV{XDG_RUNTIME_DIR}    = '/bogus/run';
    local $ENV{FPERLCRITIC_SOCKET} = undef;
    is( App::fperlcritic::Client->new->path,                                '/bogus/run/fperlcritic.sock', 'the client connects to the default socket' );
    is( App::fperlcritic::Client->new( path => '/bogus/given.sock' )->path, '/bogus/given.sock',           'or to the one that it is given' );
    local $ENV{FPERLCRITIC_SOCKET} = '/bogus/env.sock';
    is( App::fperlcritic::Client->new->path,                                '/bogus/env.sock',   'or to the one that FPERLCRITIC_SOCKET names' );
    is( App::fperlcritic::Client->new( path => '/bogus/given.sock' )->path, '/bogus/given.sock', 'and the one that it is given comes first' );
};

subtest profile => sub {
    my $client = App::fperlcritic::Client->new;
    my $home   = File::Temp->newdir;
    my $cwd    = File::Temp->newdir;
    local $ENV{HOME} = "$home";
    local $ENV{PERLCRITIC};
    delete $ENV{PERLCRITIC};
    is( $client->profile("$cwd"), q{}, 'with no profile anywhere, the empty string, which is no profile' );
    File::Slurper::Temp::write_text( "$home/.perlcriticrc", "severity = 5\n" );
    is( $client->profile("$cwd"), "$home/.perlcriticrc", 'the profile in the home directory' );
    File::Slurper::Temp::write_text( "$cwd/.perlcriticrc", "severity = 5\n" );
    is( $client->profile("$cwd"), "$cwd/.perlcriticrc", 'before it, the profile in the directory' );
    local $ENV{PERLCRITIC} = q{};
    is( $client->profile("$cwd"), q{}, 'before both, PERLCRITIC, even when it is empty, as Perl::Critic::UserProfile reads it' );
};

subtest critique => sub {
    my ( $path, $pid ) = fake_server( Cpanel::JSON::XS->new->encode( { type => 'result', output => "found\n", violations => [] } ) );
    my $client = App::fperlcritic::Client->new( path => $path );
    my $source = Encode::encode( "UTF-8", "my \$caf\N{U+00E9} = 1;\n" );
    my $reply  = $client->critique( source => $source, cwd => '/bogus', file => 'lib/Foo.pm', critic => { -severity => 3 }, format => undef );
    waitpid $pid, 0;
    is( $reply->{output}, "found\n", 'critique gives the answer of the server' );
    is(
        $request->(),
        { header => { type => 'critique', bytes => length $source, cwd => '/bogus', file => 'lib/Foo.pm', critic => { -severity => 3 } }, source => $source },
        'after it sent a request with the bytes of the source, and without the options that are undef'
    );

    ( $path, $pid ) = fake_server( Cpanel::JSON::XS->new->encode( { type => 'files', files => ['lib/Foo.pm'] } ) );
    is( App::fperlcritic::Client->new( path => $path )->perl_files( paths => ['lib'], cwd => '/bogus' ), ['lib/Foo.pm'], 'perl_files gives the files of the answer' );
    waitpid $pid, 0;
    is( $request->()->{header}, { type => 'files', cwd => '/bogus', paths => ['lib'] }, 'after a request of type files' );

    ( $path, $pid ) = fake_server( undef, Cpanel::JSON::XS->new->encode( { type => 'result', output => q{}, violations => [] } ) );
    is( App::fperlcritic::Client->new( path => $path )->critique( source => q{} )->{output}, q{}, 'a request that a server closes with no answer gets its answer from the next connection' );
    waitpid $pid, 0;
};

subtest 'the ways that a call dies' => sub {
    local $ENV{XDG_RUNTIME_DIR}    = undef;
    local $ENV{FPERLCRITIC_SOCKET} = undef;
    like( dies { App::fperlcritic::Client->new->critique( source => q{} ) }, qr/No[ ]socket/xs, 'with no socket' );
    like( dies { App::fperlcritic::Client->new( path => "$dir/none.sock" )->critique( source => q{} ) }, qr/No[ ]fperlcritic-server[ ]listens/xs, 'with nothing that listens on it' );
    like( dies { App::fperlcritic::Client->new( path => "$dir/none.sock" )->critique },                  qr/A[ ]source[ ]is[ ]required/xs,        'with no source' );

    my @answers = (
        [ [ undef, undef ],                                qr/closed[ ]with[ ]no[ ]answer/xs ],
        [ '[]',                                            qr/did[ ]not[ ]answer[ ]with[ ]an[ ]object/xs ],
        [ '{"type":"error","message":"PPI cannot parse"}', qr/answered[ ]with[ ]an[ ]error:[ ]PPI[ ]cannot[ ]parse/xs ],
        [ '{"type":"files","files":[]}',                   qr/answered[ ]with[ ]an[ ]error:[ ]no[ ]message/xs ],
    );
    foreach my $case (@answers) {
        my ( $answer, $error ) = @$case;
        my ( $path,   $pid )   = fake_server( ref $answer ? @$answer : $answer );
        like( dies { App::fperlcritic::Client->new( path => $path )->critique( source => q{} ) }, $error, "and with $error" );
        waitpid $pid, 0;
    }
};

done_testing;
