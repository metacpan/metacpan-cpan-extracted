use strict;
use warnings;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use File::Temp qw(tempfile);
use IO::Socket::INET;
use DBI;

use Developer::Dashboard::GoRoutine qw(go wait_all channel);

# R647: the channel type contract. Michael ruled the channel's
# scope expands to support ALL data types and objects, including
# the classes that die at the transport's Storable freeze today.
# Support is defined per type as observable behaviour. Two
# coupling choices are pinned explicitly, for Robin's design to
# meet or Ryan to rule against:
#   - a coderef crosses as a SNAPSHOT: it is called with the
#     closed-over values as they were at send time. A channel
#     value is a value; live coupling to the sender's variables
#     would be shared state by the back door, and share is gone.
#   - a handle (file, socket, database) crosses as the SAME open
#     stream: the routines share one process, so the receiver
#     works on the sender's stream itself - shared position,
#     shared connection - and the sender's original stays usable.
# Every crossing is eval-guarded so a type the transport cannot
# carry yet fails as assertions, never as a killed file.

sub _cross {
    my ( $name, $value ) = @_;
    channel( slot => $name, 1 );
    my $sent = eval { channel( send => $name, $value ); 1 };
    return ( undef, $@ ) if !$sent;
    my $got = eval { channel( receive => $name ) };
    return ( $got, $@ );
}

# ----------------------------------------------------------------------
# D0: the plain-data control - what already crosses must keep
# crossing unchanged.
# ----------------------------------------------------------------------
{
    my ( $got, $err ) = _cross( 't1019-plain', 'a scalar' );
    is( $got, 'a scalar', 'D0: a plain scalar crosses unchanged' );
    my ( $arr, undef ) = _cross( 't1019-arr', [ 1, 2, 3 ] );
    is_deeply( $arr, [ 1, 2, 3 ], 'D0: an array reference crosses by value' );
    my $obj = bless { n => 7 }, 'T1019Plain';
    my ( $got_obj, undef ) = _cross( 't1019-obj', $obj );
    ok( $got_obj && $got_obj->{n} == 7,
        'D0: a blessed object with plain data crosses with its data' );
}

# ----------------------------------------------------------------------
# D1: code references.
# ----------------------------------------------------------------------
{
    my ( $code, $err ) = _cross( 't1019-code', sub { return 42 } );
    ok( $code && $code->() == 42,
        'D1: a coderef crosses and the receiver can call it' );

    my $base = 40;
    channel( slot => 't1019-closure', 1 );
    my $sent = eval { channel( send => 't1019-closure', sub { return $base + 2 } ); 1 };
    $base = 99;
    my $closure = $sent ? eval { channel( receive => 't1019-closure' ) } : undef;
    ok( $closure && $closure->() == 42,
        'D1: a closure crosses with its send-time values (snapshot)' );

    channel( slot => 't1019-coderesult', 1 );
    go sub {
        my $fn = eval { channel( receive => 't1019-intocode' ) };
        my $doubled = ( $fn && ref $fn eq 'CODE' ) ? $fn->(21) : 'nocode';
        channel( send => 't1019-coderesult', $doubled );
        exit;
    };
    my $sent2 = eval { channel( send => 't1019-intocode', sub { return $_[0] * 2 } ); 1 };
    # If the send died, release the waiting routine with a marker
    # so the file reports the failure instead of hanging on it.
    channel( send => 't1019-intocode', 'nocode' ) if !$sent2;
    wait_all();
    my $doubled = eval { channel( receive => 't1019-coderesult' ) };
    is( $doubled, 42,
        'D1: a coderef crosses into a routine and is called there' );

    my ( $listcode, undef ) = _cross( 't1019-listcode', sub { return ( 1, 2, 3 ) } );
    my @parts = $listcode ? $listcode->() : ();
    is_deeply( \@parts, [ 1, 2, 3 ],
        'D1: a crossed coderef keeps its list-context return' );
}

# ----------------------------------------------------------------------
# D2: filehandles - the same open stream, shared position.
# ----------------------------------------------------------------------
{
    my ( $fh, $path ) = tempfile( UNLINK => 1 );
    print $fh "line-one\nline-two\n";
    $fh->flush;
    seek $fh, 0, 0;
    my $first = <$fh>;
    my ( $got_fh, $err ) = _cross( 't1019-fh', $fh );
    ok( $got_fh, 'D2: an open filehandle crosses' );
    my $second = $got_fh ? <$got_fh> : undef;
    is( $second, "line-two\n",
        'D2: the receiver reads on from the sender position (same stream)' );
    if ($got_fh) { print $got_fh "line-three\n"; $got_fh->flush; }
    seek $fh, 0, 0;
    my $whole = do { local $/; <$fh> };
    is( $whole, "line-one\nline-two\nline-three\n",
        'D2: a write through the received handle lands in the same file' );
    ok( seek( $fh, 0, 0 ) && defined <$fh>,
        'D2: the sender handle still works after the send' );
    close $fh;
}

# ----------------------------------------------------------------------
# D3: globs - the glob's IO slot is the same stream.
# ----------------------------------------------------------------------
{
    my ( $fh, $path ) = tempfile( UNLINK => 1 );
    print $fh "glob-line\n";
    $fh->flush;
    seek $fh, 0, 0;
    my ( $got_glob, $err ) = _cross( 't1019-glob', $fh );
    ok( $got_glob, 'D3: a handle crosses for glob-slot use' );
    my $line = $got_glob ? <$got_glob> : undef;
    is( $line, "glob-line\n", 'D3: the receiver reads through the crossed handle' );
    close $fh;
}

# ----------------------------------------------------------------------
# D4: socket objects - the same connection, both directions.
# ----------------------------------------------------------------------
{
    my $server = IO::Socket::INET->new(
        Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0,
        Proto => 'tcp', ReuseAddr => 1,
    ) or die "listen: $!";
    my $client = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $server->sockport, Proto => 'tcp',
    ) or die "connect: $!";
    my $peer = $server->accept;
    my ( $got_sock, $err ) = _cross( 't1019-sock', $client );
    ok( $got_sock, 'D4: a socket object crosses' );
    if ($got_sock) { print $got_sock "ping\n"; $got_sock->flush; }
    my $ping = $got_sock ? <$peer> : undef;
    is( $ping, "ping\n", 'D4: bytes written by the receiver reach the peer' );
    if ($peer) { print $peer "pong\n"; $peer->flush; }
    my $pong = $got_sock ? <$got_sock> : undef;
    is( $pong, "pong\n", 'D4: the receiver reads the peer reply on the same connection' );
    close $client; close $peer; close $server;
}

# ----------------------------------------------------------------------
# D5: database handles. The database is SQLite :memory:, which
# makes the same-connection point sharp: a copied or fresh handle
# would see an empty database, so reading the sender's table at
# all proves the receiver holds the sender's connection.
# ----------------------------------------------------------------------
{
    my $dbh = DBI->connect( 'dbi:SQLite:dbname=:memory:', '', '',
        { RaiseError => 1, PrintError => 0 } );
    $dbh->do('CREATE TABLE t1019 (n INTEGER)');
    $dbh->do('INSERT INTO t1019 VALUES (7)');
    my ( $got_dbh, $err ) = _cross( 't1019-dbh', $dbh );
    ok( $got_dbh, 'D5: a database handle crosses' );

    channel( slot => 't1019-dbresult', 1 );
    go sub {
        my $h = eval { channel( receive => 't1019-dbh2' ) };
        my $row = $h ? eval { $h->selectrow_array('SELECT n FROM t1019') } : undef;
        channel( send => 't1019-dbresult', defined $row ? $row : 'norow' );
        exit;
    };
    my $sent = eval { channel( send => 't1019-dbh2', $dbh ); 1 };
    channel( send => 't1019-dbh2', 'nohandle' ) if !$sent;
    wait_all();
    my $seen = eval { channel( receive => 't1019-dbresult' ) };
    is( $seen, 7, 'D5: a routine reads the sender table through the crossed handle (same connection)' );

    if ($got_dbh) { eval { $got_dbh->do('INSERT INTO t1019 VALUES (8)') }; }
    my ($count) = $dbh->selectrow_array('SELECT COUNT(*) FROM t1019');
    is( $count, 2, 'D5: an insert through the received handle is visible to the sender' );

    my $sth = $dbh->prepare('SELECT n FROM t1019 WHERE n = ?');
    my ( $got_sth, $err2 ) = _cross( 't1019-sth', $sth );
    ok( $got_sth, 'D5: a statement handle crosses' );
    my $via_sth;
    if ($got_sth) {
        eval { $got_sth->execute(7); $via_sth = $got_sth->fetchrow_array };
    }
    is( $via_sth, 7, 'D5: the receiver executes and fetches through the crossed statement handle' );
    $dbh->disconnect;
}

# ----------------------------------------------------------------------
# D6: an object whose state includes a handle crosses whole.
# ----------------------------------------------------------------------
{
    my ( $fh, $path ) = tempfile( UNLINK => 1 );
    print $fh "held-line\n";
    $fh->flush;
    seek $fh, 0, 0;
    my $holder = bless { fh => $fh, tag => 'holder' }, 'T1019Holder';
    my ( $got_holder, $err ) = _cross( 't1019-holder', $holder );
    ok( $got_holder && $got_holder->{tag} eq 'holder',
        'D6: an object holding a handle crosses whole' );
    my $line = ( $got_holder && $got_holder->{fh} ) ? readline( $got_holder->{fh} ) : undef;
    is( $line, "held-line\n", 'D6: the receiver uses the handle held by the crossed object' );
    close $fh;
}

done_testing();

__END__

=head1 NAME

t/1019-goroutine-channel-types.t - channel data-type contract pins

=head1 PURPOSE

Pins Michael's ruled scope expansion (R647): a channel carries
every data type and object, including code references,
filehandles, globs, socket objects and database handles. Support
is pinned per type as observable behaviour, with the coupling
choices stated in the file header.

=head1 WHY IT EXISTS

The transport froze values with Storable, which dies on CODE and
GLOB items, so every live-state type failed at send. These pins
define what support means for each type before the transport is
designed to carry them.

=head1 WHEN TO USE

Run whenever the channel transport changes. A red section names
a type the transport cannot carry yet.

=head1 HOW TO USE

    prove -v t/1019-goroutine-channel-types.t

=head1 WHAT USES IT

Nothing calls this file directly. It guards the channel value
transport in lib/Developer/Dashboard/GoRoutine.pm.

=head1 EXAMPLES

    channel( slot => 'work', 1 );
    channel( send => 'work', sub { return 42 } );
    my $fn = channel( receive => 'work' );
    is( $fn->(), 42 );

=head1 EXPECTED STATE

Every section passes once the transport carries the type. Until
then the census is the design brief: the sections that fail name
exactly what the transport must learn to carry.

=cut
