use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(connect_db store_for);
use Net::Nostr::RelayStore::SQLite;

my $class = 'Net::Nostr::RelayStore::SQLite';
my $dbh = connect_db(':memory:');
for my $bad ({}, {database => ''}, {database => []}, {database => "a\0b"},
             {database => 'x;y'}, {database => ':memory:', dbh => $dbh},
             {dbh => undef}, {dbh => {}}, {dbh => $dbh, typo => 1}) {
    eval { $class->new($bad) };
    like($@, qr/database|dbh|unknown/i, 'reject bad constructor arguments');
}
$dbh->begin_work;
eval { $class->new(dbh => $dbh) };
like($@, qr/transaction|AutoCommit/, 'requires idle connection');
$dbh->rollback;
eval { $class->new(dbh => connect_db(':memory:', RaiseError => 0)) };
like($@, qr/RaiseError/, 'reject handles that silently ignore errors');
my $closed = connect_db(':memory:');
$closed->disconnect;
eval { $class->new(dbh => $closed) };
like($@, qr/active/i, 'reject disconnected handle');

$dbh->do('PRAGMA user_version = 83');
my $s = $class->new({dbh => $dbh});
eval { $s->dbh($closed) };
like($@, qr/read.only/, 'cannot replace the connection');
is($dbh->selectrow_array('SELECT count(*) FROM sqlite_master'), 0, 'constructor does not deploy');
eval { $s->event_count };
like($@, qr/deploy_schema/, 'explicit deployment required');
eval { $s->query([]) };
like($@, qr/deploy_schema/, 'empty union still checks that the store is ready');
ok($s->deploy_schema, 'deploy');
ok($s->deploy_schema, 'repeat deployment');
is($dbh->selectrow_array('PRAGMA user_version'), 83, 'does not claim global schema version');
for my $operation (sub { $s->store({}) }, sub { $s->with_transaction(0) },
                   sub { $s->query(1) }, sub { $s->query([{}]) }, sub { $s->count([undef]) },
                   sub { $s->history_cursor({}) }, sub { $s->query_cursor(undef) }) {
    eval { $operation->() };
    like($@, qr/Event|callback|[Ff]ilter/, 'invalid API input rejected');
}
my $too_late = Net::Nostr::Event->new(
    pubkey => 'a' x 64, kind => 1, created_at => '9223372036854775808', content => '',
);
eval { $s->store($too_late) };
like($@, qr/created_at/, 'reject timestamp outside SQLite integer range before writing');
is($s->event_count, 0, 'out-of-range event was not stored');
$dbh->do('UPDATE nostr_schema SET version = 99');
eval { $class->new(dbh => $dbh)->deploy_schema };
like($@, qr/version/, 'unknown version refused');
is($dbh->selectrow_array('SELECT version FROM nostr_schema'), 99, 'future version untouched');

my $collision = connect_db(':memory:');
$collision->do('CREATE TABLE nostr_tags (unrelated TEXT)');
eval { store_for($collision) };
like($@, qr/nostr_tags/, 'refuse unversioned table collision');
is($collision->selectrow_array('SELECT count(*) FROM sqlite_master'), 1, 'failed deployment atomic');

my $broken = store_for();
$broken->dbh->do('DROP TRIGGER nostr_delete_tags');
eval { $broken->deploy_schema };
like($@, qr/nostr_delete_tags/, 'reject partial schema without tag cleanup');

subtest 'schema checks respect caller fetch settings' => sub {
    my $db = connect_db(':memory:', FetchHashKeyName => 'NAME_uc');
    my $store = store_for($db);
    ok(eval { $store->deploy_schema }, 'verify existing schema with uppercase keys') or diag $@;
    is($db->{FetchHashKeyName}, 'NAME_uc', 'fetch convention left untouched');
    $db->do('DROP INDEX nostr_kind');
    eval { $store->deploy_schema };
    like($@, qr/missing index nostr_kind/, 'still verifies schema objects');
};

subtest 'reject row counts returned as result sets' => sub {
    my $db = connect_db(':memory:');
    $db->do('PRAGMA count_changes = ON');
    plan skip_all => 'SQLite omits count_changes' unless $db->selectrow_array('PRAGMA count_changes');
    eval { $class->new(dbh => $db) };
    like($@, qr/count_changes/, 'reject incompatible setting at construction');
    is($db->selectrow_array('PRAGMA count_changes'), 1, 'caller setting untouched');
};
done_testing;
