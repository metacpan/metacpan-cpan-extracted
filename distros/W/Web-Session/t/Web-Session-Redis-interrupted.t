use strict;
use warnings;
use Test::More;
use IO::Select;
use IO::Socket::INET;
use POSIX ();
use Time::HiRes;

# A command interrupted while it waits for its reply must not leave this reply
# to the next command of a reused connection. The server is a fake one: each
# session holds its own ID, and the replies to the commands naming SLOW are
# delayed

plan skip_all => "Optional modules (Redis) not installed"
  unless eval { require Web::Session::Redis; };

my %id = map { ( $_ => sprintf( '%064x', ord $_ ) ) } qw(a b c d);
my $DELAY = 1;

my $listen = IO::Socket::INET->new(
    Listen    => 5,
    LocalAddr => '127.0.0.1',
    Proto     => 'tcp',
) or plan skip_all => "Unable to listen: $!";
my $server = '127.0.0.1:' . $listen->sockport;

sub bulk { return '$' . length( $_[0] ) . "\r\n$_[0]\r\n" }

sub session { return bulk(qq({"_session_id":"$_[0]","user":"$_[0]"})) }

sub reply {
    my ( $cmd, @args ) = @_;
    $cmd = lc $cmd;
    return session( $args[0] ) if ( $cmd eq 'get' );
    return "*1\r\n" . bulk( $args[0] =~ s/^user_//r )
      if ( $cmd eq 'smembers' );
    return '*' . @args . "\r\n" . join( '', map { session($_) } @args )
      if ( $cmd eq 'mget' );
    return "-ERR unknown command\r\n" if ( $cmd eq 'eval' );
    return "+OK\r\n";
}

my $pid = fork();
plan skip_all => "Unable to fork: $!" unless ( defined $pid );
unless ($pid) {
    my $sel = IO::Select->new($listen);
    my ( %buf, $slow );
    while ( my @ready = $sel->can_read(30) ) {
        foreach my $fh (@ready) {
            if ( $fh == $listen ) {
                $sel->add( scalar $listen->accept );
                next;
            }
            unless ( sysread( $fh, $buf{$fh}, 65536, length( $buf{$fh} // '' ) ) )
            {
                $sel->remove($fh);
                delete $buf{$fh};
                next;
            }
            while ( $buf{$fh} =~ /\A\*(\d+)\r\n/ ) {
                my ( $n, $pos, @cmd ) = ( $1, $+[0] );
                while ( @cmd < $n ) {
                    pos( $buf{$fh} ) = $pos;
                    last unless ( $buf{$fh} =~ /\G\$(\d+)\r\n/g );
                    my ( $len, $start ) = ( $1, $+[0] );
                    last if ( length( $buf{$fh} ) < $start + $len + 2 );
                    push @cmd, substr( $buf{$fh}, $start, $len );
                    $pos = $start + $len + 2;
                }
                last if ( @cmd < $n );
                substr( $buf{$fh}, 0, $pos, '' );
                if ( lc( $cmd[0] ) eq 'set' and $cmd[1] eq 'SLOW' ) {
                    $slow = $cmd[2];
                }
                elsif ( defined $slow and grep { $_ eq $slow } @cmd ) {
                    undef $slow;
                    Time::HiRes::sleep($DELAY);
                }
                syswrite( $fh, reply(@cmd) );
            }
        }
    }
    POSIX::_exit(0);
}
close $listen;

my $args = { server => $server, database => 1, reuse => 'k', Index => 'user' };

# Session got for $id, or the error
sub user {
    my ($id) = @_;
    my %s;
    return "error: $@"
      unless ( eval { tie %s, 'Web::Session::Redis', $id, {%$args}; 1 } );
    return $s{user};
}

sub interrupted {
    my ( $slow, $code ) = @_;
    Web::Session::Store::Redis->_getRedis( {%$args} )->set( 'SLOW', $slow );
    my $err;
    {
        local $SIG{ALRM} = sub { die "TIMEOUT\n" };
        Time::HiRes::ualarm( $DELAY * 200_000 );
        eval { $code->() };
        $err = $@;
        Time::HiRes::ualarm(0);
    }

    # The late reply must have been sent when the next command is run
    Time::HiRes::sleep( $DELAY * 1.2 );
    return $err;
}

sub ownSessions {
    my ($msg) = @_;
    is( user( $id{$_} ), $id{$_}, "$msg: $_ gets its own session" )
      foreach (qw(b c d a));
}

ownSessions('Before');

my $err = interrupted(
    $id{a},
    sub {
        my %s;
        tie %s, 'Web::Session::Redis', $id{a}, {%$args};
    }
);
like( $err, qr/^TIMEOUT/, 'Read interrupted' );
ownSessions('Read interrupted');

$err = interrupted(
    "user_$id{a}",
    sub { Web::Session::Redis->searchOn( {%$args}, 'user', $id{a} ) }
);
like( $err, qr/^TIMEOUT/, 'Search interrupted' );
ownSessions('Search interrupted');

# The connection is not used again even if the error is hidden
my $c = Web::Session::Store::Redis->_getRedis( {%$args} );
my $next;
interrupted(
    $id{a},
    sub {
        eval { $c->get( $id{a} ) };
        Time::HiRes::sleep( $DELAY * 1.2 );
        $next = eval { $c->get( $id{b} ) };
    }
);
unlike( $next // '', qr/$id{a}/, 'Hidden error: no reply of another command' );
ownSessions('Hidden error');

# An error of the server is a complete reply
$c = Web::Session::Store::Redis->_getRedis( {%$args} );
ok( !eval { $c->eval( 'return 1', 0 ); 1 }, 'Error of the server: raised' );
is( Web::Session::Store::Redis->_getRedis( {%$args} ),
    $c, 'Error of the server: connection kept' );
ownSessions('Error of the server');

kill 'TERM', $pid;
waitpid( $pid, 0 );

done_testing();
