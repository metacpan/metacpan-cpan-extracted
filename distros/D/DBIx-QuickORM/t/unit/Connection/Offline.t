# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Connection::Offline;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Map;

my $dialect = DBIx::QuickORM::Dialect->for_name('postgresql');
my $map     = DBIx::QuickORM::Map->new(tables => {t => {fields => {id => {db_type => 'integer'}}, pk => ['id']}});
my $class   = 'DBIx::QuickORM::Connection::Offline';

subtest construction => sub {
    my $conn = $class->new(dialect => $dialect, db_map => $map, raw_tables => {raw => 'sql'});
    ref_is($conn->dialect, $dialect, "It holds the dialect");
    ok($conn->db_map->table_ref('t'), "and a copy of the map");
    ref_is_not($conn->db_map, $map, "not the map itself");
    is($conn->time_zone, 'UTC', "Settings get their defaults");

    like(dies { $class->new(db_map  => $map) },                               qr/needs the 'dialect'/, "The dialect is required");
    like(dies { $class->new(dialect => $dialect) },                           qr/needs the 'db_map'/,  "and the map");
    like(dies { $class->new(dialect => $dialect, db_map => $map, dbh => 1) }, qr/takes no 'dbh'/,      "and no handle");
};

subtest stand_in => sub {
    my $conn = $class->new(dialect => $dialect, db_map => $map);
    like(dies { $conn->dbh->prepare('SELECT 1') }, qr/^An offline ORM has no database\. It builds SQL, but it cannot send any \(prepare\(\) was called on its handle\)/, "The handle croaks for any method");
    ok(!$conn->dbh->can('prepare'), "and can nothing");
};

subtest uuid_case => sub {
    require DBIx::QuickORM::Type::UUID;
    my $uuid  = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $upper = $class->new(dialect => DBIx::QuickORM::Dialect->for_name('sqlserver'), db_map => $map);
    my $lower = $class->new(dialect => $dialect,                                       db_map => $map);
    is($upper->_uuid_upper,                                                        1,         "An offline SQL Server connection writes UUIDs in upper case");
    is($lower->_uuid_upper,                                                        0,         "an offline PostgreSQL one in lower case");
    is(DBIx::QuickORM::Type::UUID->deflate($uuid, {affinity => 'string'}, $upper), uc($uuid), "so a UUID deflates in upper case offline on SQL Server");
};

subtest gone_note => sub {
    my $conn = $class->new(dialect => $dialect, db_map => $map, raw_tables => {raw => 'sql', plain => 'none'});
    like($conn->_gone_note('raw'),   qr/the schema gives it as SQL/,    "A table given as SQL says to define it with a schema block");
    like($conn->_gone_note('plain'), qr/its table class has no schema/, "as does a table class without a schema");
    is($conn->_gone_note('other'), '', "others get nothing");
};

done_testing;
