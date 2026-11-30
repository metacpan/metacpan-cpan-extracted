# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

# follow_fk and insert_fk read a link field the row lacks. That read must hold every field the row already has, or
# it would replace the row's canonical copy with a narrower one.
do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE owners (id INTEGER NOT NULL PRIMARY KEY, code VARCHAR(20) NOT NULL, name VARCHAR(20), UNIQUE (code))");
    $dbh->do("CREATE TABLE pets (id INTEGER NOT NULL PRIMARY KEY, owner_id INTEGER, name VARCHAR(20), FOREIGN KEY (owner_id) REFERENCES owners(id))");
    $dbh->do("CREATE TABLE tags (id INTEGER NOT NULL PRIMARY KEY, owner_code VARCHAR(20), FOREIGN KEY (owner_code) REFERENCES owners(code))");
    $dbh->do("INSERT INTO owners (id, code, name) VALUES (1, 'ann', 'Ann')");
    $dbh->do("INSERT INTO pets (id, owner_id, name) VALUES (1, 1, 'rex')");

    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    subtest follow_fk => sub {
        my $pet = $orm->handle('pets')->fields(['name'])->where({id => 1})->only;    # holds name, lacks owner_id
        is($pet->follow_fk('owners')->only->field('name'), 'Ann', "follow_fk reads the missing link field and follows it");
        ok($pet->is_canon,                "the row stays canonical, since the read held its other fields too");
        ok($pet->update({name => 'max'}), "so it can write");
    };

    subtest insert_fk => sub {
        my $owner = $orm->handle('owners')->fields(['name'])->where({id => 1})->only;    # holds name, lacks code
        my $tag   = $owner->insert_fk('tags', {id => 1});
        is($tag->field('owner_code'), 'ann', "insert_fk reads the missing link field and fills it in");
        ok($owner->is_canon, "the row stays canonical");

        # DuckDB refuses updates to rows another table's foreign key references, as the owner now is.
        ok($owner->update({name => 'Annie'}), "so it can write") unless $set->{family} eq 'DuckDB';
    };
};

done_testing;
