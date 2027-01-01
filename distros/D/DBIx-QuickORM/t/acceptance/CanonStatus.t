# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

my $FILE = __FILE__;

# The frame canon_status reports: [package, file, line, sub, ...], the sub given as a name or a check.
sub frame_at {
    my ($sub, $line) = @_;
    return array { item 'main'; item $FILE; item $line; item $sub; etc; };
}

# An accessor's name in a frame. Perl before 5.22 can lack Sub::Util, and then the accessor has no name.
my $ACCESSOR = sub {
    eval { require Sub::Util; 1 } ? $_[0] : match(qr/::__ANON__\z/);
};

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE people (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), bio VARCHAR(50))");
    $dbh->do("INSERT INTO people (id, name, bio) VALUES ($_, 'p$_', 'b$_')") for 1 .. 12;
    $dbh->do("CREATE TABLE pets (id INTEGER NOT NULL PRIMARY KEY, owner_id INTEGER, name VARCHAR(20), FOREIGN KEY (owner_id) REFERENCES people(id))");
    $dbh->do("INSERT INTO pets (id, owner_id, name) VALUES (1, 1, 'rex')");

    my $orm      = DBIx::QuickORM->new(dbh => $dbh, debug => 1);
    my $set_name = sub { $dbh->do("UPDATE people SET name = ? WHERE id = ?", undef, @_) };

    subtest canonical => sub {
        my $row = $orm->find(people => 1);
        is($row->canon_status, undef, "A canonical row has no status");
        is($orm->canon_status(people => $row),                undef,                   "nor through the ORM");
        is($orm->canon_status(people => $row->row_data),      undef,                   "nor its row data");
        is($orm->canon_status(people => {%{$row->row_data}}), {cause => 'not_cached'}, "A copy of the row data was never the cached copy");
    };

    subtest replaced_by_a_read => sub {
        my $one  = $orm->find(people => 2);
        my $two  = $orm->handle('people')->fields(['name'])->where({id => 2})->only;
        my $line = __LINE__ - 1;                                                       # the call above
        is($one->canon_status,                           {cause => 'replaced', by => frame_at('DBIx::QuickORM::Handle::only', $line)}, "A narrower read replaces the copy, naming the call");
        is($orm->canon_status(people => $one->row_data), $one->canon_status,                                                           "the ORM's primitive gives the same for the row data");
        is($two->canon_status,                           undef,                                                                        "the new row is canonical");

        my $three = $orm->find(people => 3);
        $orm->handle('people')->fields(['name'])->where({id => 3})->one;
        my $one_line = __LINE__ - 1;                                                   # the call above
        is($three->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::Handle::one', $one_line)}, "one names its own call too");

        like(
            dies { $one->update({name => 'x'}) },
            qr/^The row data for 'people' is no longer canonical: the row was fetched or written again elsewhere in the code, leaving this copy stale\. Last replaced by DBIx::QuickORM::Handle::only call in \Q$FILE\E at line $line\. Refresh the row/,
            "The croak names the cause and the call",
        );
    };

    subtest replaced_by_a_write => sub {
        my $one  = $orm->find(people => 3);
        my $copy = $orm->refresh_row(people => 3, data => 1, canonical => 1);
        $orm->update_row(people => $copy, {name => 'z'});
        my $line = __LINE__ - 1;    # the call above
        is($one->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::update_row', $line)}, "A write elsewhere replaces the copy, naming the write");
    };

    subtest outermost_call => sub {
        my $one = $orm->find(people => 4);
        my $two = $orm->find(people => 4);
        $set_name->('changed', 4);
        $two->refresh;
        my $line = __LINE__ - 1;    # the call above
        is(
            $one->canon_status,
            {cause => 'replaced', by => frame_at(match(qr/::refresh\z/), $line)},
            "A row's refresh calls the ORM's refresh_row, and the row's refresh is the call recorded",
        );
    };

    subtest lazy_field => sub {
        my $narrow = DBIx::QuickORM->new(dbh => $dbh, omit => {people => ['bio']}, debug => 1);

        my $one = $narrow->find(people => 5);
        my $two = $narrow->find(people => 5);
        $set_name->('lazy', 5);
        $two->field('bio');
        my $field_line = __LINE__ - 1;    # the call above
        is($one->canon_status, {cause => 'replaced', by => frame_at(match(qr/::field\z/), $field_line)}, "Reading a missing field with field() replaces the copy, naming the call");

        my $three = $narrow->find(people => 6);
        my $four  = $narrow->find(people => 6);
        $set_name->('lazier', 6);
        $four->inflated_field('bio');
        my $line = __LINE__ - 1;          # the call above
        is($three->canon_status, {cause => 'replaced', by => frame_at(match(qr/::inflated_field\z/), $line)}, "and so does inflated_field()");
    };

    subtest accessors => sub {
        my $gen = DBIx::QuickORM->new(dbh => $dbh, debug => 1, generate_row_classes => {namespace => 'CanonStatus::Gen', accessors => 1});

        for my $write (qw/set cas/) {
            my $row = $gen->find(people => 7);
            my $was = $row->row_data;
            $row->name($write => "by $write");
            my $line = __LINE__ - 1;    # the call above
            is($gen->canon_status(people => $was), {cause => 'replaced', by => frame_at($ACCESSOR->('CanonStatus::Gen::People::name'), $line)}, "A write through an accessor with $write names the accessor and its caller");
        }

        my $slim = DBIx::QuickORM->new(dbh => $dbh, debug => 1, omit => {people => ['bio']}, generate_row_classes => {namespace => 'CanonStatus::Slim', accessors => 1});
        my ($held, $other) = map { $slim->find(people => 8) } 1, 2;
        $set_name->('slim', 8);
        $other->bio;
        my $bio_line = __LINE__ - 1;    # the call above
        is($held->canon_status, {cause => 'replaced', by => frame_at($ACCESSOR->('CanonStatus::Slim::People::bio'), $bio_line)}, "and so does reading a missing field with one");

        # Two rows without owner_id. The accessor of the second one fetches it, and finds a changed name.
        my ($one, $two) = map { $gen->handle('pets')->fields(['name'])->where({id => 1})->only } 1, 2;
        $dbh->do("UPDATE pets SET name = 'max' WHERE id = 1");
        $two->owner;
        my $line = __LINE__ - 1;
        is($one->canon_status, {cause => 'replaced', by => frame_at($ACCESSOR->('CanonStatus::Gen::Pets::owner'), $line)}, "and so does a foreign key accessor that fetches its link field");
    };

    subtest follow_fk => sub {
        my $pet = $orm->handle('pets')->fields(['name'])->where({id => 1})->only;    # the cached copy lacks owner_id
        $orm->follow_fk(pets => {id => 1}, 'people');
        my $line = __LINE__ - 1;                                                     # the call above
        is($pet->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::follow_fk', $line)}, "follow_fk reading a missing link field replaces the copy, naming the call");
    };

    subtest find_or_insert => sub {
        my $one = $orm->insert(people => {id => 50, name => 'held'});
        $dbh->do('DELETE FROM people WHERE id = 50');
        my $two  = $orm->find_or_insert(people => {id => 50, name => 'again'});
        my $line = __LINE__ - 1;                                                     # the call above
        is($one->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::find_or_insert', $line)}, "find_or_insert() that inserts a deleted row again is recorded as the call");
    };

    subtest cleared => sub {
        my $one = $orm->find(people => 7);
        $orm->clear_cache(people => 7);
        my $line = __LINE__ - 1;                                                     # the call above
        is($one->canon_status, {cause => 'cache_cleared', by => frame_at('DBIx::QuickORM::clear_cache', $line)}, "Clearing one row's copy is recorded on it");
        like(dies { $one->update({name => 'x'}) }, qr/: its cached copy was cleared\. Last cleared by DBIx::QuickORM::clear_cache call in \Q$FILE\E at line $line\./, "and named in the croak");

        my $two = $orm->find(people => 8);
        $orm->clear_cache('people');
        my $table_line = __LINE__ - 1;                                               # the call above
        is($two->canon_status, {cause => 'not_cached', last_clear => frame_at('DBIx::QuickORM::clear_cache', $table_line)}, "Clearing the table walks no rows, but is given as the last clear");
        like(
            dies { $two->update({name => 'x'}) },
            qr/: the row cache holds no copy of it \(another copy took its place and is gone now, it was read around the cache or before a reconnect or a fork, its transaction rolled back, or the cache was cleared\)\. Last cache clear: DBIx::QuickORM::clear_cache call in \Q$FILE\E at line $table_line\./,
            "and named in the croak as the last clear",
        );
    };

    subtest txn => sub {
        my $before = $orm->find(people => 9);
        $orm->txn(sub {
            is($before->canon_status, {cause => 'txn'}, "A row read before the transaction is not canonical in it");
            like(dies { $before->update({name => 'x'}) }, qr/: it was read before the open transaction began, and rows from before a transaction are not canonical in it\. Refresh the row/, "and the croak says so");
        });
        is($before->canon_status, undef, "It is canonical again after the transaction");

        my $txn    = $orm->txn;
        my $inside = $orm->find(people => 9);
        $inside->update({name => 'rolled'});
        $txn->rollback;
        is($inside->canon_status->{cause}, 'rolled_back', "A row written in a transaction that rolled back says so");

        my $line;
        $orm->txn(sub {
            my ($one, $two) = map { $orm->find(people => 9) } 1, 2;
            $two->update({name => 'in block'});
            $line = __LINE__ - 1;    # the call above
            is($one->canon_status, {cause => 'replaced', by => frame_at(match(qr/::update\z/), $line)}, "A write in the block is recorded as itself, not as txn()");
        });
    };

    subtest deleted => sub {
        $dbh->do("INSERT INTO people (id, name) VALUES (20, 'gone')");
        my $one = $orm->find(people => 20);
        my $two = $orm->find(people => 20);
        $two->delete;
        my $line = __LINE__ - 1;    # the call above
        is($one->canon_status, {cause => 'deleted', by => frame_at(match(qr/::delete\z/), $line)}, "A deleted row says so, naming the delete");
    };

    subtest not_in_db => sub {
        my $new = $orm->vivify(people => {id => 30, name => 'new'});
        is($new->canon_status, {cause => 'not_in_db'}, "A row not yet inserted is not in the database");
    };

    subtest pending_collection => sub {
        skip_all "this database cannot run async queries" unless $orm->handle('people')->can_async;

        my $one = $orm->find(people => 10);
        my $it  = $orm->handle('people')->fields(['name'])->where({id => 10})->async->iter;
        $it->only;
        my $line = __LINE__ - 1;    # the call above
        is($one->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::Iterator::only', $line)}, "Rows a pending query brings arrive under the iterator read that collected them, not the call that started it");

        my $two = $orm->find(people => 11);
        my $h   = $orm->handle('people')->fields(['name'])->where({id => 11})->async;
        $h->only;
        my $handle_line = __LINE__ - 1;    # the call above
        is($two->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::Handle::only', $handle_line)}, "and under a handle's reader the same way");

        my $three = $orm->find(people => 12);
        $orm->handle('people')->fields(['name'])->where({id => 12})->async->one;
        my $one_line = __LINE__ - 1;       # the call above
        is($three->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::Handle::one', $one_line)}, "one on a pending query as well");
    };

    subtest read_around_the_cache => sub {
        my $row = $orm->handle('people')->no_cache->where({id => 1})->only;
        is($row->canon_status->{cause}, 'not_cached', "A no_cache row was never the cached copy");

        my $data = $orm->handle('people')->bare->where({id => 1})->only;
        is($orm->canon_status(people => $data)->{cause}, 'not_cached', "nor is a bare hashref");
    };

    subtest reconnected => sub {
        skip_all "this database takes one connection" unless $orm->connection->dialect->supports_second_connection($dbh);

        my $own = DBIx::QuickORM->new(connect => sub { $db->connect }, debug => 1);
        my $one = $own->find(people => 8);
        $own->reconnect;
        my $line = __LINE__ - 1;    # the call above
        is($one->canon_status, {cause => 'not_cached', last_clear => frame_at('DBIx::QuickORM::reconnect', $line)}, "For a row from before a reconnect(), that call is the last clear");

        my $two = $own->find(people => 8);
        $own->disconnect;
        $own->connect;
        $line = __LINE__ - 1;       # the call above
        is($two->canon_status, {cause => 'not_cached', last_clear => frame_at('DBIx::QuickORM::connect', $line)}, "and so is the connect() after a disconnect()");

        my $three = $own->find(people => 8);
        $own->connection->dbh->disconnect;
        $own->ensure_connected;
        $line = __LINE__ - 1;       # the call above
        is($three->canon_status, {cause => 'not_cached', last_clear => frame_at('DBIx::QuickORM::ensure_connected', $line)}, "and an ensure_connected() that opened a new connection");
    };

    subtest without_debug => sub {
        my $plain = DBIx::QuickORM->new(dbh => $dbh);

        my $one = $plain->find(people => 10);
        my $two = $plain->handle('people')->fields(['name'])->where({id => 10})->only;
        $two->update({name => 'ten'});
        is($plain->debug,      undef,                 "Without debug there is no Debug object");
        is($one->canon_status, {cause => 'replaced'}, "A replaced row still says so, with no call");
        like(
            dies { $one->update({name => 'x'}) },
            qr/^The row data for 'people' is no longer canonical: the row was fetched or written again elsewhere in the code, leaving this copy stale\. Construct the ORM with debug => 1 to record which call did it\. Refresh the row/,
            "and its croak says how to record the call",
        );

        my $three = $plain->find(people => 11);
        $plain->clear_cache(people => 11);
        is($three->canon_status, {cause => 'not_cached'}, "A cleared key cannot be told apart from a copy read around the cache");

        my $traced = $orm->find(people => 11);
        my $was    = $traced->row_data;
        $orm->update_row(people => $traced, {name => 'e11'});
        is($orm->canon_status(people => $was), {cause => 'replaced', by => array { item 'main'; item $FILE; item __LINE__ - 1; item 'DBIx::QuickORM::update_row'; end }}, "With debug the frame has four values: package, file, line, and the call");
    };
};

done_testing;
