# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test;

# Row data that a rolled-back transaction or savepoint held never writes. A row it inserted stays blocked, and any
# other row is repaired by refresh(), unless the refresh finds it gone.
do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE people (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), note VARCHAR(20))");
    $dbh->do("CREATE TABLE people_copy (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), note VARCHAR(20))");
    $dbh->do("CREATE TABLE pets (id INTEGER NOT NULL PRIMARY KEY, person_id INTEGER NOT NULL, name VARCHAR(20), FOREIGN KEY (person_id) REFERENCES people (id))");

    my $savepoints = DBIx::QuickORM->new(dbh => $dbh)->connection->dialect->supports_savepoints;
    my $name_of    = sub { scalar $dbh->selectrow_array("SELECT name FROM people WHERE id = ?", undef, $_[0]) };
    my $blocked    = qr/it was read or written in a transaction that rolled back\. Refresh the row/;
    my $gone       = qr/it was inserted in a transaction that rolled back, so it is not in the database\. Build a new row/;
    my $id         = 0;

    for my $lookup (qw/Identity Scoped/) {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => $lookup);

        subtest "$lookup: insert" => sub {
            my $row;
            $orm->txn(sub {
                $row = $orm->insert(people => {id => ++$id, name => 'ins'}, read_back => 'off');
                $_[0]->rollback;
            });
            ok(!$row->is_in_db, "A row inserted in a rolled-back transaction is not in the database");
            is($row->field('name'), 'ins', "Its held fields can be read");
            like(dies { $row->field('note') },                             $gone, "Fetching a field it does not hold croaks");
            like(dies { $row->insert },                                    $gone, "insert() croaks");
            like(dies { $row->modify({name => 'x'}) },                     $gone, "modify() croaks");
            like(dies { $row->update({name => 'x'}) },                     $gone, "update() croaks");
            like(dies { $row->cas_update({name => 'x'}) },                 $gone, "cas_update() croaks");
            like(dies { $row->delete },                                    $gone, "delete() croaks");
            like(dies { $row->refresh },                                   $gone, "refresh() croaks, so nothing repairs it");
            like(dies { $orm->refresh_row(people => $row) },               $gone, "and so does refresh_row() given the row");
            like(dies { $orm->update_row(people => $row, {name => 'x'}) }, $gone, "update_row() croaks");

            # A handle's refusal names the caller's line, not the handle's.
            my $line;
            my $err = dies { $line = __LINE__; $orm->handle('people')->insert($row->row_data) };
            like($err, $gone,                                   "A handle's insert() croaks");
            like($err, qr/at \Q${\__FILE__}\E line $line\.?$/m, "and names the caller's line");
            $err = dies { $line = __LINE__; $orm->handle('people')->insert_many([$row->row_data]) };
            like($err, $gone,                                   "A handle's insert_many() croaks");
            like($err, qr/at \Q${\__FILE__}\E line $line\.?$/m, "and names the caller's line");
            is($name_of->($id), undef, "Nothing was written");
        };

        # A handle's option errors name the caller's line, not the handle's.
        subtest "$lookup: a handle's option errors" => sub {
            my $line;
            my $err = dies { $line = __LINE__; $orm->handle('people')->refresh_row({id => 1}, bogus => 1) };
            like($err, qr/Unknown argument/,                    "A handle's refresh_row() refuses an unknown option");
            like($err, qr/at \Q${\__FILE__}\E line $line\.?$/m, "and names the caller's line");
            $err = dies { $line = __LINE__; $orm->handle('people')->update_row({id => 1}, {name => 'x'}, bogus => 1) };
            like($err, qr/Unknown argument/,                    "A handle's update_row() refuses an unknown option");
            like($err, qr/at \Q${\__FILE__}\E line $line\.?$/m, "and names the caller's line");
        };

        # insert() and modify() check for rolled-back row data before they check whether the row is in the database, so
        # on a rolled-back row that is still there they advise a refresh.
        subtest "$lookup: insert() and modify() on a rolled-back row still in the database" => sub {
            my $key = ++$id;
            $orm->insert(people => {id => $key, name => 'orig'});
            my $row;
            $orm->txn(sub { $row = $orm->handle('people')->where({id => $key})->one; $row->update({name => 'rolled back'}); $_[0]->rollback });
            like(dies { $row->insert },                $blocked, "insert() advises a refresh");
            like(dies { $row->modify({name => 'x'}) }, $blocked, "and so does modify()");
            is($name_of->($key), 'orig', "and the database still holds the row as it was");
        };

        subtest "$lookup: update" => sub {
            my $row = $orm->insert(people => {id => ++$id, name => 'before'});
            $orm->txn(sub {
                $row->refresh->update({name => 'during'});
                $_[0]->rollback;
            });
            ok($row->is_in_db, "A row updated in a rolled-back transaction is still in the database");
            like(dies { $row->update({name => 'x'}) },                                         $blocked, "but update() croaks");
            like(dies { $row->delete },                                                        $blocked, "and delete() croaks");
            like(dies { $orm->update_row(people => $row, {name => 'x'}, enforce_canon => 0) }, $blocked, "even with enforce_canon => 0");
            ok(lives { $row->refresh }, "refresh() works");
            is($row->field('name'), 'before', "and reads the value from before");
            ok(lives { $row->update({name => 'after'}) }, "after which the row writes");
            is($name_of->($id), 'after', "and the write is there");
        };

        subtest "$lookup: read" => sub {
            my $held = $orm->insert(people => {id => ++$id, name => 'read'});
            my $row;
            $orm->txn(sub {
                $row = $orm->find(people => $id);
                $_[0]->rollback;
            });
            like(dies { $row->update({name => 'x'}) }, $blocked, "A row only read in a rolled-back transaction cannot write");
            ok(lives { $row->refresh->update({name => 'fixed'}) }, "until refresh()");
            is($name_of->($id), 'fixed', "and the write is there");
        };

        # Row data that is not canonical keeps its values when a missing field is read, and the new value joins them. The
        # row cache may hold the same hash in an older level.
        subtest "$lookup: a missing field read in a transaction that rolls back" => sub {
            my %write = (
                'the ORM' => sub { $orm->handle('people')->where({id => $id})->update({note => 'during'}) },
                'own SQL' => sub { $dbh->do("UPDATE people SET note = 'during' WHERE id = $id") },
            );
            for my $case (map { my $how = $_; map { [$how, $_] } $savepoints ? (0, 1) : 0 } sort keys %write) {
                my ($how, $nested) = @$case;
                $orm->insert(people => {id => ++$id, name => 'part', note => 'before'});
                my $where = ($nested ? 'in a savepoint' : 'in a transaction') . " that $how wrote in";
                my $outer = $nested ? $orm->txn : undef;
                my $row   = $orm->handle('people')->fields([qw/id name/])->where({id => $id})->one;
                $orm->txn(sub {
                    $write{$how}->();
                    is($row->field('note'), 'during', "A missing field read $where has the value that was written there");
                    $_[0]->rollback;
                });
                is($orm->find(people => $id)->field('note'), 'before', "After the rollback find() gives the stored value");
                ok($orm->find(people => $id)->is_canon, "in a canonical row");
                ok(!$row->is_canon,                     "The row that read the field is not canonical");
                like(dies { $row->update({name => 'x'}) }, $blocked, "and cannot write");
                is($row->refresh->field('note'), 'before', "until refresh(), which reads the value from before");
                ok(lives { $row->update({name => 'fixed'}) }, "after which the row writes");
                $outer->commit if $outer;
                is($name_of->($id), 'fixed', "and the write is there");
            }
        };

        subtest "$lookup: a missing field read in a transaction that commits" => sub {
            $orm->insert(people => {id => ++$id, name => 'part', note => 'before'});
            my $row = $orm->handle('people')->fields([qw/id name/])->where({id => $id})->one;
            $orm->txn(sub { is($row->field('note'), 'before', "A row from before the transaction reads a missing field in it") });
            ok($row->is_canon,                              "and is canonical after the commit");
            ok(lives { $row->update({name => 'written'}) }, "so it can write");
            is($name_of->($id), 'written', "and the write is there");
        };

        # A level that stored a hash and then dropped it still makes it rolled_back. cas_update() passes
        # enforce_canon => 0, so only the rolled-back refusal stops it.
        subtest "$lookup: hashes a level dropped" => sub {
            my %case = (
                'a sibling updated' => sub { my ($r1, $r2) = @_; $r1->update({name => 'upd'}) },
                'deleted'           => sub { $orm->delete_row(people => {id => $_[0]->field('id')}, enforce_canon => 0) },
                'cache cleared'     => sub { $orm->clear_cache },
            );
            for my $name (sort keys %case) {
                $orm->insert(people => {id => ++$id, name => $name});
                my ($r1, $r2);
                $orm->txn(sub {
                    $r1 = $orm->find(people => $id);
                    $r2 = $orm->find(people => $id);
                    $case{$name}->($r1, $r2);
                    $_[0]->rollback;
                });
                like(dies { $r2->cas_update({name => 'x'}) }, $blocked, "$name: a row read in the rolled-back transaction cannot cas_update()");
                is($name_of->($id), $name, "$name: nothing was written");
            }
        };

        subtest "$lookup: inserting again, and linked rows" => sub {
            my $row;
            $orm->txn(sub {
                $row = $orm->insert(people => {id => ++$id, name => 'again'});
                $_[0]->rollback;
            });
            like(dies { my $r = $orm->insert(people => $row) },           $gone, "insert() given the row croaks");
            like(dies { my $r = $orm->insert(people => $row->row_data) }, $gone, "and given its hash");
            like(dies { my $r = $orm->insert_many(people => [$row]) },    $gone, "and so does insert_many()");
            like(dies { my $r = $row->insert_fk('pets', {id => $id}) },   $gone, "A row it inserted cannot take linked rows");

            $orm->insert(people => {id => ++$id, name => 'parent'});
            my $parent;
            $orm->txn(sub {
                $parent = $orm->find(people => $id);
                $_[0]->rollback;
            });
            like(dies { my $r = $parent->insert_fk('pets', {id => $id}) }, $blocked, "A parent only read in it cannot either, until refreshed");
            ok(lives { $parent->refresh->insert_fk('pets', {id => $id}) }, "after which it can");
        };

        subtest "$lookup: txn and full" => sub {
            for my $entry (qw/txn full/) {
                my $row;
                $orm->txn(sub {
                    $row = $orm->insert(people => {id => ++$id, name => "ins_$entry"}, read_back => $entry);
                    $_[0]->rollback;
                });
                like(dies { $row->update({name => 'x'}) }, $gone, "'$entry': a row inserted in a rolled-back transaction croaks on update()");
                is($name_of->($id), undef, "'$entry': and was not written");

                $row = $orm->insert(people => {id => ++$id, name => 'before'});
                $orm->txn(sub {
                    $row->refresh->update({name => 'during'}, read_back => $entry);
                    $_[0]->rollback;
                });
                like(dies { $row->update({name => 'x'}) }, $blocked, "'$entry': a row updated in a rolled-back transaction croaks on update()");
                ok(lives { $row->refresh->update({name => 'after'}, read_back => $entry) }, "'$entry': until refresh()");
                is($name_of->($id), 'after', "'$entry': and the write is there");

                next unless $savepoints;
                $orm->txn(sub {
                    my $inner;
                    $orm->txn(sub { $inner = $orm->insert(people => {id => ++$id, name => "sp_$entry"}, read_back => $entry); $_[0]->rollback });
                    like(dies { $inner->update({name => 'x'}) }, $gone, "'$entry': a row inserted in a rolled-back savepoint croaks on update()");
                    $orm->txn(sub { $row->refresh->update({name => 'inner'}, read_back => $entry); $_[0]->rollback });
                    like(dies { $row->update({name => 'x'}) }, $blocked, "'$entry': a row updated in a rolled-back savepoint croaks on update()");
                    ok(lives { $row->refresh->update({name => 'outer'}, read_back => $entry) }, "'$entry': until refresh()");
                });
                is($name_of->($id - 1), 'outer', "'$entry': and the outer transaction commits the write");
            }
        };

        # A refresh that finds a rolled-back read gone repairs nothing: the row is deleted and stays blocked for good.
        subtest "$lookup: a rolled-back read whose row is then deleted" => sub {
            my $key = ++$id;
            $orm->insert(people => {id => $key, name => 'there'});
            my $row;
            $orm->txn(sub { $row = $orm->handle('people')->fields(['id', 'name'])->where({id => $key})->one; $_[0]->rollback });
            $dbh->do("DELETE FROM people WHERE id = ?", undef, $key);
            like(dies { $row->refresh }, qr/no longer in the table 'people'/, "refresh() croaks that the row is gone");
            is(DBIx::QuickORM::RowState->state($row->row_data), 'deleted', "and marks it deleted");
            my $gone  = qr/gone from the database, and its data came from a transaction that rolled back\. Build a new row/;
            my $data  = $row->row_data;
            my %calls = (
                'insert()'                            => sub { $row->insert },
                'modify()'                            => sub { $row->modify({id   => $key + 1000}) },
                'update()'                            => sub { $row->update({name => 'x'}) },
                'cas_update()'                        => sub { $row->cas_update({name => 'x'}, cas => ['name']) },
                'delete()'                            => sub { $row->delete },
                'refresh()'                           => sub { $row->refresh },
                'load()'                              => sub { $row->load('note') },
                'load_all()'                          => sub { $row->load_all },
                'field() of a missing field'          => sub { $row->field('note') },
                'the ORM\'s insert() of the row'      => sub { $orm->insert(people => $row) },
                'the ORM\'s insert() of its row data' => sub { $orm->insert(people => $data) },
                'insert_many()'                       => sub { $orm->insert_many(people => [$row]) },
                'a handle\'s insert()'                => sub { $orm->handle('people')->insert($data) },
                'the connection\'s insert()'          => sub { $orm->connection->insert(people => $data) },
                'the connection\'s insert_many()'     => sub { $orm->connection->insert_many(people => [$data]) },
                'insert_fk()'                         => sub { $row->insert_fk(pets => {id => $key, name => 'p'}) },
                'find_or_insert()'                    => sub { $orm->find_or_insert(people => $data) },
                'the ORM\'s cas_update()'             => sub { $orm->cas_update(people => $row, {name => 'x'}, cas => ['name']) },
            );
            for my $call (sort keys %calls) {
                my $err = dies { $calls{$call}->() };
                like($err, $gone, "$call croaks, and says to build a new row");
                unlike($err, qr/Refresh the row/, "$call gives no advice to refresh");
            }
            is($name_of->($key), undef, "and the row stays gone");
        };

        # Row data from a rolled-back transaction is not marked gone when its row is deleted without a refresh. Every
        # insert path refuses it with advice to refresh, until a refresh finds it gone.
        for my $how ('a raw delete', 'a bulk delete with mark_deleted') {
            subtest "$lookup: a rolled-back write whose row $how removed" => sub {
                my $key = ++$id;
                $orm->insert(people => {id => $key, name => 'orig'});
                my $row;
                $orm->txn(sub { $row = $orm->handle('people')->where({id => $key})->one; $row->update({name => 'rolled back'}); $_[0]->rollback });
                if ($how eq 'a raw delete') { $dbh->do("DELETE FROM people WHERE id = ?", undef, $key) }
                else                        { $orm->handle('people')->where({id => $key})->delete(mark_deleted => 1) }

                my $data  = $row->row_data;
                my %calls = (
                    'insert()'                            => sub { $row->insert },
                    'the ORM\'s insert() of the row'      => sub { $orm->insert(people => $row) },
                    'the ORM\'s insert() of its row data' => sub { $orm->insert(people => $data) },
                    'insert_many()'                       => sub { $orm->insert_many(people => [$row]) },
                    'a handle\'s insert()'                => sub { $orm->handle('people')->insert($data) },
                    'the connection\'s insert()'          => sub { $orm->connection->insert(people => $data) },
                    'the connection\'s insert_many()'     => sub { $orm->connection->insert_many(people => [$data]) },
                    'find_or_insert()'                    => sub { $orm->find_or_insert(people => $data) },
                    'an insert into another table'        => sub { $orm->insert(people_copy => $data) },
                );
                like(dies { $calls{$_}->() }, $blocked, "$_ croaks, and advises a refresh") for sort keys %calls;
                ok(lives { $orm->insert(people_copy => {%$data}) }, "A copy of the row data inserts");

                like(dies { $row->refresh },                 qr/no longer in the table 'people'/,         "A refresh finds the row gone");
                like(dies { $orm->insert(people => $data) }, qr/gone from the database.*Build a new row/, "and then an insert says to build a new row");
                is($name_of->($key), undef, "The rolled-back values were never written");
            };
        }

        # The same refresh inside a transaction that rolls back: the rollback undoes the deleted mark, so the row is
        # blocked again.
        subtest "$lookup: a rolled-back read refreshed as gone in a transaction that rolls back" => sub {
            my $key = ++$id;
            $orm->insert(people => {id => $key, name => 'orig'});
            my $row;
            $orm->txn(sub { $row = $orm->handle('people')->where({id => $key})->one; $row->update({name => 'rolled back'}, enforce_canon => 0); $_[0]->rollback });
            $orm->txn(sub {
                $dbh->do("DELETE FROM people WHERE id = ?", undef, $key);
                ok(dies { $row->refresh }, "refresh() in the transaction finds the row gone");
                $_[0]->rollback;
            });
            is(DBIx::QuickORM::RowState->state($row->row_data), 'rolled_back', "After its rollback the row is rolled_back again");
            ok(dies { $row->update({name => 'x'}, enforce_canon => 0) }, "and a write croaks");
            ok(dies { $row->insert },                                    "and so does insert()");
            is($name_of->($key), 'orig', "and the database still holds the row as it was");
        };

        subtest "$lookup: savepoints" => sub {
            return pass("No savepoints on $set->{name}") unless $savepoints;

            my $row = $orm->insert(people => {id => ++$id, name => 'sp'});
            $orm->txn(sub {
                $orm->txn(sub { $row->refresh->update({name => 'inner'}) });
                $_[0]->rollback;
            });
            like(dies { $row->update({name => 'x'}) }, $blocked, "A savepoint commit, then a root rollback, blocks the row");
            $row->refresh;

            $orm->txn(sub {
                $orm->txn(sub { $row->refresh->update({name => 'inner'}); $_[0]->rollback });
                like(dies { $row->update({name => 'x'}) }, $blocked, "An inner savepoint rollback blocks the row in the outer transaction");
                ok(lives { $row->refresh->update({name => 'outer'}) }, "until refresh()");
            });
            is($name_of->($id), 'outer', "and the outer transaction commits the write");
        };
    }

    # Identity moves an entry a savepoint reads again from the database out of the enclosing level, so a savepoint
    # rollback drops it and the next read builds new row data. A savepoint commit hands it back.
    subtest "Identity: entries a savepoint reads again" => sub {
        return pass("No savepoints on $set->{name}") unless $savepoints;
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Identity');

        $orm->insert(people => {id => ++$id, name => 'kept'});
        my $row;
        $orm->txn(sub {
            $row = $orm->find(people => $id);
            $orm->txn(sub { $orm->find(people => $id, cache => 0) });
        });
        ok($row->is_canon,                            "A row the savepoint read again, and committed, stays canonical");
        ok(lives { $row->update({name => 'kept2'}) }, "and writable");

        $orm->insert(people => {id => ++$id, name => 'dropped'});
        my ($blocked_inside, $after);
        $orm->txn(sub {
            $row = $orm->find(people => $id);
            $orm->txn(sub { $orm->find(people => $id, cache => 0); $_[0]->rollback });
            $blocked_inside = DBIx::QuickORM::RowState->blocked($row->row_data) ? 1 : 0;
            $after          = $orm->find(people => $id);
        });
        is($blocked_inside, 1, "A row the savepoint read again, then rolled back, is blocked");
        ok($after->row_data != $row->row_data,          "and the next read builds new row data");
        ok(lives { $after->update({name => 'fresh'}) }, "which can write");
        like(dies { $row->update({name => 'x'}) }, $blocked, "while the old row cannot");
    };

    # A savepoint update stores a new hash. The enclosing level keeps its earlier copy, which a savepoint rollback
    # leaves canonical and writable, while the savepoint's own hash cannot write.
    subtest "Identity: a savepoint write that rolls back" => sub {
        return pass("No savepoints on $set->{name}") unless $savepoints;
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Identity');

        $orm->insert(people => {id => ++$id, name => 'before'});
        my ($held, $inner, $same, $state, $name, $wrote);
        $orm->txn(sub {
            my $row = $orm->find(people => $id);
            $held = $row->row_data;
            $orm->txn(sub { $row->update({name => 'inside'}); $inner = $row->row_data; $_[0]->rollback });
            my $after = $orm->find(people => $id);
            $same  = $after->row_data == $held;
            $state = DBIx::QuickORM::RowState->state($after->row_data);
            $name  = $after->field('name');
            $wrote = lives { $after->update({name => 'after'}) };
        });
        ok($same, "The next read returns the enclosing level's copy");
        is($state, undef,    "with no row state");
        is($name,  'before', "and the value from before the savepoint");
        ok($wrote, "and it can write");
        is(DBIx::QuickORM::RowState->state($inner), 'rolled_back', "The savepoint's own hash is rolled back");
    };

    # Each modify() copies the last copy. A copy follows at most one hash for the stored mark, so a long run of them
    # costs nothing per state check.
    subtest "Identity: many modify() calls on a vivified row" => sub {
        my $orm    = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Identity');
        my $row    = $orm->vivify(people => {id => ++$id, name => 'a'});
        my $warned = warns {
            $row->modify({name => "n$_"}) for 1 .. 300;
            $row->insert;
        };
        is($warned, 0, "No deep recursion warnings");
        ok($row->is_in_db, "and the row is in the database");
    };

    # An update in a transaction carries the inserted mark from the canonical copy to a bare hash only when that
    # transaction inserted a row. Without one, nothing is carried, even for a key an earlier rolled-back insert used.
    subtest "Identity: a bare hash updated in a transaction" => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Identity');

        $orm->txn(sub { my $out = $orm->insert(people => {id => ++$id, name => 'gone'}); $_[0]->rollback });
        my $row = $orm->insert(people => {id => $id, name => 'again'});
        my $out;
        $orm->txn(sub { $out = $orm->update_row(people => {id => $id, name => 'again'}, {name => 'bare'}, enforce_canon => 0) });
        is(DBIx::QuickORM::RowState->state($out), undef,  "With no insert in the transaction, the bare hash's update carries no mark");
        is($name_of->($id),                       'bare', "and is written");
        ok(lives { $row->refresh->update({name => 'after'}) }, "and the row writes after it");

        my $bare;
        $orm->txn(sub {
            my $new = $orm->insert(people => {id => ++$id, name => 'new'});
            $bare = $orm->update_row(people => {id => $id, name => 'new'}, {name => 'x'}, enforce_canon => 0);
            $_[0]->rollback;
        });
        like(dies { $orm->update_row(people => $bare, {name => 'y'}) }, $gone, "After an insert in the transaction, the bare hash carries the inserted mark, so a rollback blocks it");
    };

    subtest "Unchecked is exempt" => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Unchecked');
        my $row = $orm->insert(people => {id => ++$id, name => 'un'});
        my ($read, $ins);
        $orm->txn(sub {
            $row->refresh->update({name => 'during'});
            $read = $orm->find(people => $id);
            $ins  = $orm->insert(people => {id => $id + 1, name => 'gone'});
            $_[0]->rollback;
        });
        ok(lives { $row->update({name => 'kept'}) }, "A row updated in a rolled-back transaction still writes");
        ok(lives { $read->update({name => 'kept'}) }, "and so does a row read in it");
        like(dies { $ins->update({name => 'x'}) }, $gone, "but a row it inserted is still blocked");
        $id++;
    };
};

done_testing;
