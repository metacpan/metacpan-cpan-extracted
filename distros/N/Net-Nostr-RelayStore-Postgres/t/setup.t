use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema connect_db event store_for unicode_schema);
use Net::Nostr::RelayStore::Postgres;
my $class = 'Net::Nostr::RelayStore::Postgres';
for my $args ( {}, {bogus=>1}, {dbh=>undef}, {dbh=>bless({}, 'Fake')},
    {dsn=>[]}, {dsn=>'dbi:SQLite::memory:'}, {dsn=>"dbi:Pg:x\0bad"},
    {dsn=>'dbi:Pg:', password=>[]}, {dbh=>undef,dsn=>'dbi:Pg:'}, {dbh=>1,username=>'x'}) {
    eval { $class->new($args) };
    ok($@, 'reject invalid constructor input');
}

SKIP: {
    skip 'set NOSTR_TEST_PG_DSN for live tests', 1 unless $ENV{NOSTR_TEST_PG_DSN};
    subtest 'question mark placeholders required' => sub {
        my $db = connect_db(pg_placeholder_dollaronly => 1);
        eval { $class->new(dbh => $db) };
        like($@, qr/pg_placeholder_dollaronly/, 'reject incompatible handle at construction');
        ok($db->{pg_placeholder_dollaronly}, 'caller setting unchanged');
        $db->{pg_placeholder_dollaronly} = 0;
        my $store = $class->new(dbh => $db);
        $db->{pg_placeholder_dollaronly} = 1;
        eval { $store->deploy_schema };
        like($@, qr/pg_placeholder_dollaronly/, 'check again before deployment');
        is($db->pg_ping, 1, 'no transaction left open');
    };
    for my $initial (0, 1) {
        subtest "schema pinned across pg_enable_utf8 changes from $initial" => sub {
            my $db = unicode_schema();
            $db->{pg_enable_utf8} = $initial;
            my $s = store_for($db);
            my $note = event(123);
            $s->store($note);
            $db->do('SET search_path TO pg_catalog');
            $db->{pg_enable_utf8} = 1 - $initial;
            is(eval { $s->event_count }, 1, 'reads original schema') or diag $@;
            ok(eval { $s->deploy_schema }, 'schema checks use original identifiers') or diag $@;
            is(eval { $s->get_by_id($note->id)->id }, $note->id, 'bound lookup succeeds') or diag $@;
            is($db->{pg_enable_utf8}, 1 - $initial, 'driver setting unchanged');
            is($db->selectrow_array('SHOW search_path'), 'pg_catalog', 'search path unchanged');
        };
    }
    subtest 'borrowed connection and schema' => sub {
        my $schema = test_schema();
        my $db = connect_db(FetchHashKeyName => 'NAME_uc', pg_bool_tf => 1);
        for my $setting ([RaiseError=>0], [HandleError=>sub { 1 }], [HandleSetErr=>sub { 1 }]) {
            my $db = connect_db();
            $db->{$setting->[0]} = $setting->[1];
            eval { $class->new(dbh => $db) };
            like($@, qr/RaiseError|handler/, 'requires reliable errors');
        }
        $db->do('CREATE TABLE receipts (n integer)');
        $db->do('BEGIN');
        $db->do('INSERT INTO receipts VALUES (1)');
        eval { $class->new(dbh => $db) };
        like($@, qr/idle/, 'refuse SQL BEGIN');
        $db->do('ROLLBACK');
        is($db->selectrow_array('SELECT count(*) FROM receipts'), 0, 'caller transaction untouched');
        my $s = $class->new({dbh => $db});
        is($s->dbh, $db, 'same handle');
        eval { $s->dbh(1) };
        like($@, qr/read-only/, 'read only');
        eval { $s->event_count };
        like($@, qr/deploy_schema/, 'explicit deployment');
        $db->do('CREATE TABLE nostr_tags (unrelated integer)');
        eval { $s->deploy_schema };
        like($@, qr/nostr_tags/, 'reject table collision');
        is($db->selectrow_array("SELECT to_regclass('nostr_events')"), undef, 'failed deployment is atomic');
        $db->do('DROP TABLE nostr_tags');
        $db->do('SET search_path TO pg_catalog');
        ok($s->deploy_schema, 'deploy to original schema');
        ok($s->deploy_schema, 'idempotent');
        $db->{pg_placeholder_dollaronly} = 1;
        my $calls = 0;
        eval { $s->with_transaction(sub { $calls++ }) };
        like($@, qr/pg_placeholder_dollaronly/, 'reject changed mode before starting work');
        is($calls, 0, 'callback never entered');
        $db->{pg_placeholder_dollaronly} = 0;
        for my $bad (sub { $s->store({}) }, sub { $s->with_transaction(0) },
                     sub { $s->query(1) }, sub { $s->query([Net::Nostr::Filter->new, {}]) },
                     sub { $s->count([undef]) }, sub { $s->history_cursor({}) },
                     sub { $s->query_cursor(undef) }) {
            eval { $bad->() };
            like($@, qr/Event|callback|[Ff]ilter/, 'reject malformed API input');
            is($db->pg_ping, 1, 'no open transaction after error');
        }
        my $too_late = Net::Nostr::Event->new(
            pubkey => 'a' x 64, kind => 1, created_at => '9223372036854775808', content => '',
        );
        eval { $s->store($too_late) };
        like($@, qr/created_at/, 'timestamp must fit a PostgreSQL bigint');
        $s->store(event(5));
        is($db->selectrow_array("SELECT count(*) FROM $schema.nostr_events"), 1, 'qualified tables');
        is($db->selectrow_array('SHOW search_path'), 'pg_catalog', 'caller setting unchanged');
        $db->do("SET search_path TO $schema");
        $db->begin_work;
        eval { $s->clear };
        like($@, qr/AutoCommit|idle/, 'no externally managed writes');
        $db->rollback;
        $db->do('UPDATE nostr_schema SET version = 2');
        eval { $s->deploy_schema };
        like($@, qr/version/, 'reject incompatible version');
        eval { $s->event_count };
        like($@, qr/deploy_schema/, 'failed deployment invalidates store');
        $db->do('UPDATE nostr_schema SET version = 1');
        $db->do('ALTER TABLE nostr_tags DROP CONSTRAINT nostr_tags_event_id_fkey');
        eval { $s->deploy_schema };
        like($@, qr/cascade|foreign key/i, 'reject schema without automatic tag cleanup');
        $db->do('ALTER TABLE nostr_tags ADD FOREIGN KEY (event_id) REFERENCES nostr_events(id) ON DELETE CASCADE');
        $db->do('DROP INDEX nostr_kind');
        eval { $s->deploy_schema };
        like($@, qr/nostr_kind/, 'reject missing index');
        undef $s;
        ok($db->{Active}, 'caller still connected');
        $db->disconnect;
        eval { $class->new(dbh => $db) };
        like($@, qr/active/, 'disconnected handle');
        my $own = $class->new(dsn => $ENV{NOSTR_TEST_PG_DSN});
        is($own->dbh->{Driver}{Name}, 'Pg', 'DSN constructor');
    };
}
done_testing;
