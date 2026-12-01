# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::LookupTable;

{

    package My::Stub::Connection;
    sub new          { bless {}, shift }
    sub db_map       { 'the map' }
    sub retain_cache { 1 }
    sub debug        { 'the debug' }
    sub row_states   { 'the row states' }
}

subtest construction => sub {
    like(dies { DBIx::QuickORM::LookupTable->new }, qr/^'connection' is required/, "connection is required");

    my $conn   = My::Stub::Connection->new;
    my $lookup = DBIx::QuickORM::LookupTable->new(connection => $conn);
    is(
        [$lookup->db_map, $lookup->retain, $lookup->debug, $lookup->row_states],
        ['the map',       1,               'the debug',    'the row states'],
        "Each setting comes from the connection",
    );

    my $given = DBIx::QuickORM::LookupTable->new(connection => $conn, db_map => 'mine', retain => 0, debug => undef, row_states => 'rs');
    is([$given->db_map, $given->retain, $given->debug, $given->row_states], ['mine', 0, undef, 'rs'], "unless given, even as false or undef");

    ref_is($lookup->connection, $conn, "It holds the connection");
    undef $conn;
    is($lookup->connection, undef, "weakly");
};

done_testing;
