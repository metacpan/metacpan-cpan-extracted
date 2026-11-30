use strict;
use Test::More;

# update() with a fake handle, without DBD::Cassandra: the driver counts the
# rows returned (0 for an UPDATE) and a CQL UPDATE is an upsert, so update()
# must not look the session up after it
require_ok('Web::Session::Store::Cassandra');

our @sql;
{

    package FakeCassandraSth;
    sub bind_param        { 1 }
    sub execute           { push @main::sql, $_[0]->{sql}; 1 }
    sub rows              { 0 }
    sub finish            { 1 }
    sub fetchrow_arrayref { undef }

    package FakeCassandraDbh;
    sub prepare_cached   { bless { sql => $_[1] }, 'FakeCassandraSth' }
    sub quote_identifier { qq{"$_[1]"} }
}

my $store   = Web::Session::Store::Cassandra->new;
my $session = {
    args => {
        Handle => bless( { Driver => { Name => 'Cassandra' } },
            'FakeCassandraDbh' ),
        Index => '',
    },
    data       => { _session_id => 'id1' },
    serialized => '{"_session_id":"id1"}',
};
is( $store->update($session), 1, 'update() returns true' );
is_deeply( [ map { /^\s*(\w+)/ } @sql ], ['UPDATE'], 'No lookup after it' );

SKIP: {
    skip 'Optional modules (DBD::Cassandra) not installed', 1
      unless eval { require DBD::Cassandra; 1 };
    use_ok('Web::Session::Cassandra');
}

done_testing();
