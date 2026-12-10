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
        is($one->canon_status, {cause => 'replaced'}, "Reading a missing field with field() replaces the copy, but field() reaches it through inflated_field(), so no call is recorded");
        like(dies { $one->update({name => 'x'}) }, qr/leaving this copy stale\. Refresh the row/, "and the croak leaves the call out");

        my $three = $narrow->find(people => 6);
        my $four  = $narrow->find(people => 6);
        $set_name->('lazier', 6);
        $four->inflated_field('bio');
        my $line = __LINE__ - 1;    # the call above
        is($three->canon_status, {cause => 'replaced', by => frame_at(match(qr/::inflated_field\z/), $line)}, "Called directly, the reader is recorded");
    };

    subtest follow_fk => sub {
        my $pet = $orm->handle('pets')->fields(['name'])->where({id => 1})->only;    # the cached copy lacks owner_id
        $orm->follow_fk(pets => {id => 1}, 'people');
        my $line = __LINE__ - 1;                                                     # the call above
        is($pet->canon_status, {cause => 'replaced', by => frame_at('DBIx::QuickORM::follow_fk', $line)}, "follow_fk reading a missing link field replaces the copy, naming the call");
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
            qr/: the row cache holds no copy of it \(it was read around the cache, its transaction rolled back, or the cache was cleared\)\. Last cache clear: DBIx::QuickORM::clear_cache call in \Q$FILE\E at line $table_line\./,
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
        is($inside->canon_status->{cause}, 'not_cached', "A row written in a transaction that rolled back has no cached copy");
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

    subtest without_debug => sub {
        my $plain = DBIx::QuickORM->new(dbh => $dbh);
        my $slot  = 0;
        my $mock  = mock 'DBIx::QuickORM::LookupTable::Identity' => (around => [_store => sub { my $orig = shift; $slot++ if $_[0]->{debug} && $_[0]->{debug}->{caller}; $orig->(@_) }]);

        my $one = $plain->find(people => 10);
        my $two = $plain->handle('people')->fields(['name'])->where({id => 10})->only;
        $two->update({name => 'ten'});
        is($plain->debug,      undef,                 "Without debug there is no Debug object to hold a caller slot");
        is($one->canon_status, {cause => 'replaced'}, "A replaced row still says so, with no call");
        like(
            dies { $one->update({name => 'x'}) },
            qr/^The row data for 'people' is no longer canonical: the row was fetched or written again elsewhere in the code, leaving this copy stale\. Construct the ORM with debug => 1 to record which call did it\. Refresh the row/,
            "and its croak says how to record the call",
        );

        my $three = $plain->find(people => 11);
        $plain->clear_cache(people => 11);
        is($three->canon_status, {cause => 'not_cached'}, "A cleared key cannot be told apart from a copy read around the cache");

        $slot = 0;
        my $traced = $orm->find(people => 11);
        my $line   = __LINE__ + 1;
        $traced->update({name => 'eleven'});
        ok($slot, "With debug the update sets it");
        my $was = $traced->row_data;
        $orm->update_row(people => $traced, {name => 'e11'});
        is($orm->canon_status(people => $was), {cause => 'replaced', by => array { item 'main'; item $FILE; item __LINE__ - 1; item 'DBIx::QuickORM::update_row'; end }}, "recording a frame of four: package, file, line, and the call");
    };
};

done_testing;
