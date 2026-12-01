use strict;
use warnings;
use Test::More;

# Timeouts added to PostgreSQL DataSources, so that a request doesn't wait
# for the TCP timeout of the system when the server stops answering

no warnings 'once';
use_ok('Web::Session::_common');

{
    no warnings 'redefine';
    my $known = 1;
    local *Web::Session::_common::_tcpUserTimeout = sub { $known };
    my $dsn = sub { Web::Session::_common::_pgDataSource( $_[0] ) };

    is(
        $dsn->('dbi:Pg:dbname=sessions;host=db'),
        'dbi:Pg:dbname=sessions;host=db;connect_timeout=5;tcp_user_timeout=10000',
        'PostgreSQL: timeouts added'
    );
    is(
        $dsn->('dbi:Pg:dbname=sessions;'),
        'dbi:Pg:dbname=sessions;connect_timeout=5;tcp_user_timeout=10000',
        'Trailing semicolon'
    );
    is(
        $dsn->('DBI:Pg:dbname=s;Connect_Timeout=2'),
        'DBI:Pg:dbname=s;Connect_Timeout=2;tcp_user_timeout=10000',
        "Caller's value kept"
    );
    is(
        $dsn->('dbi:Pg:tcp_user_timeout=0;dbname=s'),
        'dbi:Pg:tcp_user_timeout=0;dbname=s;connect_timeout=5',
        "Caller's value kept, also first"
    );
    is( $dsn->('dbi:mysql:database=s'), 'dbi:mysql:database=s',
        'Other drivers: unchanged' );
    is( $dsn->(undef), undef, 'No DataSource: unchanged' );

    $known = 0;
    is(
        $dsn->('dbi:Pg:dbname=s'),
        'dbi:Pg:dbname=s;connect_timeout=5',
        'libpq < 12: no tcp_user_timeout'
    );

    local %Web::Session::_common::PG_TIMEOUTS = ();
    is( $dsn->('dbi:Pg:dbname=s'), 'dbi:Pg:dbname=s', 'Disabled' );
}

SKIP: {
    skip 'DBD::Pg is needed', 1 unless eval { require DBD::Pg; 1 };
    ok( defined Web::Session::_common::_tcpUserTimeout(),
        'Support of tcp_user_timeout checked without a server' );
}

# Connections opened to the server of PG_DSN carry the options (or the
# values of PG_DSN): handles of the class methods and of the pool. No table
# needed
SKIP: {
    skip 'PG_DSN is not set', 6 unless ( $ENV{PG_DSN} );
    require Web::Session::PgJSON;
    my $args = {
        DataSource => $ENV{PG_DSN},
        UserName   => $ENV{PG_USER},
        Password   => $ENV{PG_PASSWORD},
    };
    ( my $expected = Web::Session::_common::_pgDataSource( $ENV{PG_DSN} ) ) =~
      s/^dbi:Pg://i;
    my %dbh;
    eval {
        $dbh{'class methods'} =
          Web::Session::PgJSON->_classDbh( { %$args, KeepConnections => 0 } );
        $dbh{pool} = Web::Session::Store::Postgres->_lend($args)->{dbh};
        my $store = Web::Session::Store::Postgres->new;
        $store->connection( { args => { %$args, KeepConnections => 0 } } );
        $dbh{'reused handle'} = $store->{dbh};
        1;
    } or diag $@;
    foreach my $k ( 'class methods', 'pool', 'reused handle' ) {
        my $name = $dbh{$k} ? $dbh{$k}->{Name} : '';
        is( $name, $expected, "$k: options of the DataSource" );
        my $n = () = $name =~ /connect_timeout\s*=/gi;
        is( $n, 1, "$k: connect_timeout given once" );
    }
}

done_testing();
