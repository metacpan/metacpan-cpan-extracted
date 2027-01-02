use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema connect_db store_for event);
test_schema();

my $reader = store_for(connect_db());
my $event = event(1, tags => [['t','one']]);

for my $committed (0, 1) {
    subtest "disconnect at commit, durable = $committed" => sub {
        my $db = connect_db();
        my $store = store_for($db);
        my ($calls, $rollbacks) = (0, 0);
        $db->{Callbacks} = {
            commit => sub {
                my ($writer) = @_;
                delete $writer->{Callbacks}{commit};
                $writer->commit if $committed;
                $writer->disconnect;
                die "lost commit response\n";
            },
            rollback => sub { $rollbacks++; return },
        };
        my $result = eval {
            $store->with_transaction(sub { $calls++; $store->store($event) });
        };
        is($@, "lost commit response\n", 'propagate original error');
        is($result, undef, 'no success result');
        is($calls, 1, 'no callback replay');
        is($rollbacks, 0, 'no rollback on dead connection');
        is($reader->event_count, $committed, 'independent reader sees actual outcome');
        eval { $store->with_transaction(sub { $calls++ }) };
        like($@, qr/active/, 'reject disconnected handle before native calls');
        is($calls, 1, 'no more callbacks');
    };
}

my $dbh = connect_db();
my $store = store_for($dbh);

$dbh->do('CREATE TABLE parent (id INTEGER PRIMARY KEY)');
$dbh->do('CREATE TABLE child (id INTEGER REFERENCES parent DEFERRABLE INITIALLY DEFERRED)');
eval {
    $store->with_transaction(sub {
        $store->clear;
        $dbh->do('INSERT INTO child VALUES (42)');
    });
};
like($@, qr/foreign key/i, 'real deferred failure at commit');
ok($dbh->{AutoCommit} && $dbh->pg_ping == 1, 'both layers returned to autocommit');
is($store->event_count, 1, 'clear rolled back on writer');
is($reader->event_count, 1, 'clear rolled back for independent reader');
is($dbh->selectrow_array('SELECT count(*) FROM child'), 0, 'failed application write rolled back');

eval {
    $store->with_transaction(sub {
        $store->clear;
        $dbh->do('INSERT INTO parent VALUES (1)');
        eval { $dbh->do('INSERT INTO parent VALUES (1)') };
    });
};
like($@, qr/aborted/, 'caught statement failure cannot report success');
is($reader->event_count, 1, 'statement failure restored event');

$dbh->do(q{ALTER TABLE nostr_tags ADD CHECK (created_at <> 2)});
my $bad = event(2, tags => [['t','two']]);
eval {
    $store->with_transaction(sub {
        $store->clear;
        eval { $store->store($bad) };
    });
};
like($@, qr/check constraint|aborted/i, 'caught tag failure aborts the transaction');
ok($reader->get_by_id($event->id), 'original event retained');
is($reader->event_count, 1, 'no partial body retained');
$dbh->do(q{CREATE FUNCTION suppress() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$});
$dbh->do('CREATE TRIGGER suppress BEFORE DELETE ON nostr_events FOR EACH ROW EXECUTE FUNCTION suppress()');
for my $delete (sub { $store->delete_by_id($event->id) },
    sub { $store->delete_matching($event->pubkey, [$event->id], [], 0) },
    sub { $store->clear }) {
    eval { $delete->() };
    like($@, qr/delet|clear/i, 'reject suppressed deletion');
    is($reader->event_count, 1, 'event remains');
}

$dbh->do('DROP TRIGGER suppress ON nostr_events');
my ($first, $last) = map { event($_, kind => 30023, tags => [['d','x'], ['t','two']]) } (3, 4);
my $address = '30023:' . $last->pubkey . ':x';
for my $case (
    ['delete_by_id', sub { $store->delete_by_id($last->id) }],
    ['IDs', sub { $store->delete_matching($last->pubkey, [$first->id, $last->id], [], 0) }],
    ['coordinate', sub { $store->delete_matching($last->pubkey, [], [$address], 4) }],
    ['clear', sub { $store->clear }],
) {
    subtest "suppressed tag cascade in $case->[0]" => sub {
        $dbh->do('TRUNCATE nostr_events, nostr_tags');
        $store->store($_) for ($first, $last);
        $dbh->do(q{CREATE TRIGGER suppress BEFORE DELETE ON nostr_tags
                   FOR EACH ROW WHEN (OLD.created_at = 4) EXECUTE FUNCTION suppress()});
        eval { $case->[1]->() };
        like($@, qr/tag.*delet/i, 'tag cleanup failure reported');
        is($reader->event_count, 2, 'all event deletions rolled back');
        is($reader->dbh->selectrow_array('SELECT count(*) FROM nostr_tags'), 4, 'all tags restored');
        is($dbh->pg_ping, 1, 'connection idle');
        $dbh->do('DROP TRIGGER suppress ON nostr_tags');
        $case->[1]->();
        ok(eval { $store->store($last) }, 'retry cleans up tags and allows reinsertion');
    };
}

done_testing;
