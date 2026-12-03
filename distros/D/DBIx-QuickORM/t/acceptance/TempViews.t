# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;
use DBIx::QuickORM::Value qw/binary/;

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    my $blob = {PostgreSQL => 'BYTEA', MySQL => 'BLOB', MariaDB => 'BLOB', SQLite => 'BLOB', DuckDB => 'BLOB'}->{$family};
    my $dbh  = $db->connect;
    $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), active INTEGER, token $blob)");
    $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER, title VARCHAR(20))");

    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    $orm->insert(users => {id => 1, name    => "bob's", active => 1, token => binary("\x00\xffa")});
    $orm->insert(users => {id => 2, name    => 'ann',   active => 0, token => binary("\x01")});
    $orm->insert(users => {id => 3, name    => 'cy',    active => 1, token => binary("\x02")});
    $orm->insert(posts => {id => 1, user_id => 1,       title  => 'hi'});

    unless ($orm->connection->dialect->supports_temp_views) {
        like(dies { $orm->temp_view(\"SELECT 1") }, qr/The \w+ dialect has no temporary views/, "$family has no temporary views, so temp_view croaks");
        return;
    }

    my $names = sub { [map { $_->{name} } $_[0]->handle->order_by('id')->all] };

    subtest forms => sub {
        my $v = $orm->temp_view(\"SELECT id, name FROM users WHERE active = 1");
        isa_ok($v, ['DBIx::QuickORM::Source::Table::Temp'], "SQL makes a view");
        is($v->kind, 'view', "of kind view");
        ok($orm->db_map->table_ref($v->name)->{view} && $orm->db_map->table_ref($v->name)->{temp}, "in the map as a temporary view");
        is($names->($v), ["bob's", 'cy'], "that reads its rows");

        my $b = $orm->temp_view(\["SELECT id, name FROM users WHERE name = ? OR id = ?", "bob's", 3], name => 'by_name');
        is($b->name,     'by_name',       "A name can be given");
        is($names->($b), ["bob's", 'cy'], "Binds are written into the view, quotes and all");

        my $h = $orm->temp_view($orm->handle('users')->where({active => 1, name => {'!=' => 'cy'}})->fields(['id', 'name']));
        is($names->($h), ["bob's"], "A handle's query makes a view, its binds written in");

        my $j = $orm->temp_view($orm->handle('posts')->join('users', via => {user_id => 'id'})->fields({title => 'posts.title', author => 'users.name'}));
        is([map { "$_->{title}:$_->{author}" } $j->handle->all], ["hi:bob's"], "So does a join");

        my $bin = $orm->temp_view($orm->handle('users')->where({token => binary("\x00\xffa")})->fields(['id']));
        is([map { $_->{id} } $bin->handle->all], [1], "A binary bind is written in as a binary literal");

        $_->drop for $v, $b, $h, $j, $bin;
        is([$orm->temp_tables], [], "Dropped, they are gone");
    };

    subtest pk => sub {
        my $v = $orm->temp_view(\"SELECT id, name FROM users", pk => ['id']);
        is($orm->db_map->pk($v->name), ['id'],                  "pk gives the view a primary key");
        is($orm->find($v->name => 3),  {id => 3, name => 'cy'}, "so find works on it");
        like(dies { $orm->temp_view(\"SELECT id FROM users", pk => ['nope']) }, qr/'pk' names the field 'nope', which the view '\w+' does not have/, "A pk field the view lacks croaks");
        is([grep { m/^qorm_tmp_/ } $orm->temp_tables], [$v->name], "and leaves no view behind");
        $v->drop;
    };

    subtest over_temp_table => sub {
        my $t = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer', primary_key => 1}) });
        $t->handle->insert({id => 7});
        my $v = $orm->temp_view($orm->handle($t->name));
        is([map { $_->{id} } $v->handle->all], [7], "A view can read a temporary table");

        if ($family eq 'PostgreSQL') {
            like(dies { $t->drop }, qr/depend/, "PostgreSQL refuses to drop a table a view depends on");
            $v->drop;
            $t->drop;
        }
        else {
            $t->drop;
            like(dies { $v->handle->all }, qr/\S/, "$family drops the table and leaves the view failing on use");
            $v->drop;
        }
    };

    subtest handle_kept => sub {
        my $h = $orm->handle('users')->where({active => 1})->fields(['id', 'name']);
        my $v = $h->temp_view(pk => ['id']);
        ref_is($h->temp_view, $v, "A handle keeps the view it made");
        is($orm->find($v->name => 3)->{name}, 'cy', "with its pk");
        like(dies { $h->temp_view(pk => ['id']) }, qr/already keeps the temporary view/, "Arguments croak while it exists");
        $v->drop;
        my $again = $h->temp_view(rebuild => 1);
        ok($again->is_live && $again != $v, "rebuild makes it again");
        $again->drop;
    };

    subtest transactions => sub {
        my $v;
        is(
            dies {
                $orm->txn(sub { $v = $orm->temp_view(\"SELECT id FROM users"); die "undo\n" })
            },
            "undo\n",
            "A block that throws"
        );
        ok(!$v->is_live, "rolls back a view created in it");
        like(dies { $v->handle }, qr/no longer exists: rolled back/, "which says so");
    };
};

done_testing;
