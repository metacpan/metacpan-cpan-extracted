# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

my $N = 0;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), prefs VARCHAR(100))");
    $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, author_id INTEGER NOT NULL, editor_id INTEGER, title VARCHAR(20), FOREIGN KEY (author_id) REFERENCES users(id), FOREIGN KEY (editor_id) REFERENCES users(id))");

    my $ns  = 'AccA::S' . ++$N;
    my $orm = DBIx::QuickORM->new(dbh => $dbh, generate_row_classes => {namespace => $ns, accessors => 1}, types => {users => {prefs => 'JSON'}});

    subtest fields => sub {
        my $ann = $orm->insert(users => {id => 1, name => 'Ann', prefs => {theme => 'dark'}});

        is($ann->prefs, {theme => 'dark'}, "A read returns the inflated value");
        like($ann->prefs(raw => 1), qr/"theme"\s*:\s*"dark"/, "raw => 1 returns the database form");

        is($ann->name(set => 'Ann B'),                                                    1,       "set writes the field");
        is($orm->connection->dbh->selectrow_array("SELECT name FROM users WHERE id = 1"), 'Ann B', "to the database");
        is($ann->prefs(set => undef),                                                     1,       "set => undef");
        is($ann->prefs,                                                                   undef,   "writes NULL");

        is($ann->name(cas => 'Ann C'), 1, "cas writes when the database still has the row's value");
        $orm->connection->dbh->do("UPDATE users SET name = 'Someone' WHERE id = 1");
        is($ann->name(cas => 'Ann D'), 0,       "and returns 0 when it does not");
        is($ann->name,                 'Ann C', "leaving the row as it was");

        $orm->connection->dbh->do("UPDATE users SET name = NULL WHERE id = 1");
        $ann->refresh;
        is($ann->name(cas => 'Ann E'), 1, "cas compares a NULL value with IS NULL");

        my $partial = $orm->handle('users')->fields(['id'])->one;
        is($partial->name, 'Ann E', "A read of a field the row did not fetch loads it");
    };

    subtest fks => sub {
        my $bo   = $orm->insert(users => {id => 2, name => 'Bo'});
        my $post = $orm->insert(posts => {id => 1, author_id => 2, title => 'First'});
        $orm->insert(posts => {id => 2, author_id => 2, title => 'Second'});

        isa_ok($post->author, [ref($bo)], "A one-row link returns the row");
        is($post->author->field('name'), 'Bo', "the row it points at");

        my @sql;
        my $mock = on_execute { push @sql => $_[0] };
        is($post->editor, undef, "An undef link field gives undef");
        is(\@sql,         [],    "without a query");
        undef $mock;

        my $h = $bo->posts_via_author;
        isa_ok($h, ['DBIx::QuickORM::Handle'], "A many-row link returns a handle");
        is([sort map { $_->field('title') } $h->all],        ['First', 'Second'], "on the rows that point here");
        is($h->where({title => 'Second'})->one->field('id'), 2,                   "that chains");
    };

    subtest error_handler => sub {
        my $cy   = $orm->insert(users => {id => 3, name => 'Cy'});
        my $post = $orm->insert(posts => {id => 3, author_id => 3, title => 'Third'});

        my $msg;
        eval { die "disk full\n"; 1 } or $msg = 'Could not save ' . $post->title . ' by ' . $post->author->name . ": $@";
        is($msg, "Could not save Third by Cy: disk full\n", "Reading a field or a linked row leaves \$@ alone");

        eval { die "disk full\n"; 1 } or $post->title(set => 'Failed');
        is([$post->title, $@], ['Failed', "disk full\n"], "and so does a write");

        like(dies { $post->title('x') },  qr/^title\(\) takes options/,       "A field accessor that croaks still sets it");
        like(dies { $post->author('x') }, qr/^author\(\) takes no arguments/, "and so does a foreign key accessor");
    };

    subtest partitions => sub {
        skip_all "PostgreSQL 12 and later have foreign keys to partitioned tables" unless $set->{family} eq 'PostgreSQL' && $dbh->{pg_server_version} >= 120000;
        $dbh->do($_)
            for (
            "CREATE TABLE events (id INTEGER PRIMARY KEY, title VARCHAR(20)) PARTITION BY RANGE (id)",
            "CREATE TABLE events_a PARTITION OF events FOR VALUES FROM (0) TO (10)",
            "CREATE TABLE events_b PARTITION OF events FOR VALUES FROM (10) TO (20)",
            "CREATE TABLE tags (id INTEGER PRIMARY KEY, event_id INTEGER REFERENCES events (id))",
            );
        my $orm = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, generate_row_classes => {namespace => "${ns}::Part", accessors => 1});
        is([sort grep { $orm->db_map->table_ref($_)->{partition} } keys %{$orm->db_map->tables}], ['events_a', 'events_b'], "The map marks the partitions");

        $orm->insert(events => {id => 5, title => 'launch'});
        my $tag = $orm->insert(tags => {id => 1, event_id => 5});
        is($tag->event->title,                                     'launch', "A foreign key to a partitioned table has an accessor to the whole table");
        is($orm->handle('events')->find(5)->tags_via_event->count, 1,        "and one back");

        my $row = $orm->handle('events_a')->find(5);
        is($row->tags_via_event->count,                   1, "A row read from a partition has that accessor too");
        is($row->follow_fk('tags')->count,                1, "and its links can be followed");
        is($orm->handle('events_a')->join('tags')->count, 1, "and joined");
    };
};

done_testing;
