use strict;
use warnings;
no warnings 'once';
use Socket;
use Test::More;

use_ok('Web::Session::_common');

# A handle as the ping() callback of DBI sees it
package FakeDbh;
sub new {
    my ( $class, %attr ) = @_;
    bless { Active => 1, Driver => { Name => 'mysql' }, %attr }, $class;
}

package main;

socketpair( my $mine, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC )
  or die "socketpair: $!";
my $fd = fileno($mine);

# Returns true if ping() is skipped (the callback undefines $_)
sub skipped {
    my ($dbh) = @_;
    local $_ = 'ping';
    my $res = Web::Session::_common::_lazyPing($dbh);
    return ( !defined $_ and $res ) ? 1 : 0;
}

my $dbh = FakeDbh->new( mysql_sockfd => $fd );
is( skipped($dbh), 0, 'First reuse: pinged' );
is( skipped($dbh), 1, 'Reused again at once, quiet socket: not pinged' );
ok( $dbh->{private_ws_seen}, 'Time of the reuse kept' );

$dbh->{private_ws_seen} -= $Web::Session::_common::PING_AFTER;
is( skipped($dbh), 0, 'Reused after $PING_AFTER seconds: pinged' );

syswrite( $server, 'x' );
is( skipped($dbh), 0, 'Something to read (end of file, reset): pinged' );
sysread( $mine, my $buf, 1 );
is( skipped($dbh), 1, 'Read: not pinged anymore' );

close($server);
is( skipped($dbh), 0, 'Closed by the server: pinged' );

for (
    [ 'MariaDB', mariadb_sockfd => $fd ],
    [ 'Pg',      pg_socket      => $fd ],
  )
{
    my ( $driver, %sock ) = @$_;
    socketpair( my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC ) or die $!;
    my $h = FakeDbh->new(
        Driver => { Name => $driver },
        ( keys %sock )[0] => fileno($a)
    );
    skipped($h);
    is( skipped($h), 1, "$driver: socket checked" );
}

$dbh = FakeDbh->new( Driver => { Name => 'SQLite' } );
skipped($dbh);
is( skipped($dbh), 0, 'SQLite (no socket): pinged' );

$dbh = FakeDbh->new( mysql_sockfd => $fd, Active => 0 );
skipped($dbh);
is( skipped($dbh), 0, 'Inactive handle: pinged' );

$dbh = FakeDbh->new( mysql_sockfd => -1 );
skipped($dbh);
is( skipped($dbh), 0, 'No socket: pinged' );

# After an error (a connection lost without a word keeps a quiet socket), the
# next reuse pings the handle
socketpair( my $mine2, my $server2, AF_UNIX, SOCK_STREAM, PF_UNSPEC ) or die $!;
$dbh = FakeDbh->new( mysql_sockfd => fileno($mine2) );
skipped($dbh);
is( skipped($dbh), 1, 'Before an error: not pinged' );
Web::Session::_common::_pingNext( 'Lost connection', $dbh );
is( skipped($dbh), 0, 'After an error of the handle: pinged' );
is( skipped($dbh), 1, 'Then not pinged anymore' );
Web::Session::_common::_pingNext( 'Lost connection',
    { Type => 'st', Database => $dbh } );
is( skipped($dbh), 0, 'After an error of a statement: pinged' );

SKIP: {
    skip 'DBD::SQLite is needed', 3
      unless eval { require DBI; require DBD::SQLite; 1 };
    my $attr = sub {
        Web::Session::_common->_forkSafeAttr(
            { RaiseError => 1, PrintError => 0, @_ } );
    };
    my $h = DBI->connect_cached( 'dbi:SQLite::memory:', '', '', $attr->() );
    $h->{private_ws_seen} = time;
    ok( !eval { $h->do('SELECT * FROM missing'); 1 }, 'Failed query: dies' );
    is( $h->{private_ws_seen}, undef, 'Failed query: next reuse pings' );
    my $own = sub { 1 };
    is( $attr->( HandleError => $own )->{HandleError},
        $own, "Caller's HandleError kept" );
}

# The callbacks are the same hash for every handle: connect_cached() keys its
# cache with the attributes
is(
    Web::Session::_common->_forkSafeAttr( {} )->{Callbacks},
    Web::Session::_common->_forkSafeAttr( {} )->{Callbacks},
    'Same callbacks for every handle'
);

done_testing();
