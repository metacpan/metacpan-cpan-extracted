# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), active INTEGER DEFAULT 1)");
    $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER, title VARCHAR(20))");
    $dbh->do("CREATE VIEW active_users AS SELECT id, name FROM users WHERE active = 1");
    $dbh->do("INSERT INTO users (id, name, active) VALUES (1, 'bob', 1), (2, 'ann', 0), (3, 'cy', 1)");
    $dbh->do("INSERT INTO posts (id, user_id, title) VALUES (1, 1, 'hi')");

    subtest scanned => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
        my $v   = $orm->db_map->table_ref('active_users');
        ok($v->{view}, "A view is in the map, marked as one");
        is($v->{pk},                                                                                                                     undef,         "with no primary key");
        is([map { $_->{name} } $orm->handle('active_users')->order_by('id')->all],                                                       ['bob', 'cy'], "Its rows read through a handle");
        is($orm->handle('active_users')->count,                                                                                          2,             "and count");
        is([map { $_->data->{'users.name'} } $orm->handle('posts')->join('active_users', via => {user_id => 'id'}, as => 'users')->all], ['bob'],       "A view joins like a table");
        like(dies { $orm->find(active_users => 1) }, qr/The table 'active_users' has no primary key/, "and cannot be found by key");
    };

    subtest computed_text => sub {
        $dbh->do("CREATE VIEW loud_users AS SELECT id, UPPER(name) AS loud FROM users");
        my $orm  = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        my $loud = $orm->handle('loud_users');
        is($loud->where({loud => 'ANN'})->one->field('id'), 2, "A condition on a computed text field of a view finds its row");
        is($loud->where({loud => ['ANN', 'CY']})->count,    2, "and so does a list of values");
    };

    subtest computed_uuid => sub {
        skip_all "only SQLite gives a computed field no type" unless $family eq 'SQLite';
        my $uuid = '0190a6e8-1d2c-7c3b-9f00-000000000001';
        $dbh->do("CREATE TABLE devices (uuid BLOB NOT NULL PRIMARY KEY)");
        $dbh->do("CREATE VIEW last_device AS SELECT MAX(uuid) AS uuid FROM devices");
        my $orm = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        $orm->insert(devices => {uuid => $uuid});
        is($orm->handle('last_device')->where({uuid => $uuid})->one->field('uuid'), $uuid, "The UUID type still takes such a field");
    };

    subtest declared_pk => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, pks => {active_users => ['id']});
        is($orm->db_map->pk('active_users'), ['id'], "pks gives a view its primary key");
        my $row = $orm->find(active_users => 3);
        is($row, {id => 3, name => 'cy'}, "find works on it");
        ok($orm->is_canon(active_users => $row), "and its rows are canonical");

        like(dies { DBIx::QuickORM->new(dbh => $dbh, pks => {users        => ['id']}) },   qr/The table 'users' already has a primary key \(id\), so neither 'pks' nor the 'pk' of a table sub/, "pks on a table with a primary key croaks");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, pks => {active_users => ['nope']}) }, qr/'pks' names the field 'nope' of the table 'active_users', which is not in/,                        "and on a field the view lacks");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, pks => {nope         => ['id']}) },   qr/'pks' names the table 'nope', which is not in the database map/,                                   "and on an unknown name");
    };

    subtest declared_fk => sub {
        # The view's key and foreign key come from the view DSL.
        {

            package My::Test::TitledPosts;
            use DBIx::QuickORM::DSL ':view';
            view titled_posts => sub {
                pk 'id';
                fk users => {user_id => 'id'};
            };

            package My::Test::TitledORM;
            use DBIx::QuickORM::DSL ':orm';
            orm { tables ['My::Test::TitledPosts'] };
        }

        # Post 5 belongs to user 3: a join on the wrong column would find another user, or none.
        $dbh->do("INSERT INTO posts (id, user_id, title) VALUES (5, 3, 'yo')");
        $dbh->do("CREATE VIEW titled_posts AS SELECT id, user_id, title FROM posts");
        my $orm = My::Test::TitledORM->new(dbh => $dbh, rescan => 1);
        is($orm->db_map->pk('titled_posts'),              ['id'],                         "The view DSL's pk gives the view its key");
        is($orm->db_map->table_ref('titled_posts')->{fk}, {users => [{user_id => 'id'}]}, "and fk a foreign key");

        my $post = $orm->find(titled_posts => 5);
        is($post->follow_fk('users')->only->field('name'), 'cy', "follow_fk from a view row goes through the declared key");

        my $fields = sub {
            my ($row, @f) = @_;
            return {map { $_ => $row->field($_) } @f};
        };
        is(
            [map { [$fields->($_->row('titled_posts'), qw/id user_id title/), $fields->($_->row('users'), qw/id name/)] } $orm->handle('titled_posts')->join('users')->order_by('titled_posts.id')->all],
            [
                [{id => 1, user_id => 1, title => 'hi'}, {id => 1, name => 'bob'}],
                [{id => 5, user_id => 3, title => 'yo'}, {id => 3, name => 'cy'}],
            ],
            "A join from the view pairs each post with its own user"
        );

        $dbh->do("DROP VIEW titled_posts");
        $dbh->do("DELETE FROM posts WHERE id = 5");
    };

    subtest table_pk => sub {
        $dbh->do("CREATE TABLE tags (tag VARCHAR(20) NOT NULL UNIQUE, note VARCHAR(20))");
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, rescan => 1, pks => {tags => ['tag']});
        is($orm->db_map->pk('tags'), ['tag'], "pks gives a table with no primary key one");
        $orm->insert(tags => {tag => 'a', note => 'x'});
        $orm->update_row(tags => $orm->find(tags => 'a'), {note => 'y'});
        is($orm->find(tags => 'a')->{note}, 'y', "and find and row writes use it");
        $orm->delete_row(tags => $orm->find(tags => 'a'));
        is($orm->handle('tags')->count, 0, "deletes too");
    };

    subtest materialized => sub {
        skip_all "materialized views are PostgreSQL's" unless $family eq 'PostgreSQL';
        $dbh->do("CREATE MATERIALIZED VIEW user_names AS SELECT id, name FROM users");
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, rescan => 1);
        is({%{$orm->db_map->table_ref('user_names')}, fields => T()}, {name => 'user_names', fields => T(), view => 1, materialized => 1, pk => undef, unique => [], fk => {}}, "A materialized view is a view, marked materialized");
        is(scalar($orm->handle('user_names')->all),                   3,                                                                                                        "and reads like one");
        like(dies { $orm->insert(user_names => {id => 9, name => 'x'}) }, qr/materialized view/i, "The database refuses writes to it");
    };
};

done_testing;
