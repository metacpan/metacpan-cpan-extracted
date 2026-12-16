# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/LookupTable/Identity.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any example
# has no copy in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::LookupTable::Identity;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    my $orm = DBIx::QuickORM->new(credentials => \%credentials);

    # SYNOPSIS
    {
        my $id  = $orm->insert(users => {name => 'Zed'})->field('id');
        my $one = $orm->find(users => $id);
        my $two = $orm->handle('users')->where({id => $id})->only;       # the same row data as $one

        # a separate lookup table, with its own row state, apart from the ORM's
        my $lookup = DBIx::QuickORM::LookupTable::Identity->new(
            connection => $orm->connection,
            row_states => DBIx::QuickORM::RowState->new,
        );

        my $bob = $lookup->ingest(
            users => {
                id   => 1,
                name => 'Bob',
            },
        );
        my $canon = $lookup->is_canon(users => $bob);    # 1

        $lookup->begin_root;                             # a transaction
        my $held = $lookup->lookup(users => {id => 1});  # undef, because a transaction never reads the outside level

        $lookup->push_level;                             # a savepoint
        my $robert = $lookup->store(
            users => {
                id   => 1,
                name => 'Robert',
            },
        );
        $lookup->commit_level;                           # savepoint commit
        $lookup->commit_level;                           # root commit

        my $now = $lookup->lookup(users => {id => 1});   # $robert
        my $old = $lookup->is_canon(users => $bob);      # 0

        is($canon, 1,     "ingest made it canon");
        is($held,  undef, "the outside level is not read in a transaction");
        ref_is($now, $robert, "the commits brought the write outside");
        is($old, 0, "the old hash is no longer canon");
        ref_is($two->row_data, $one->row_data, "one row hash for the row");
    }

    my $lookup = DBIx::QuickORM::LookupTable::Identity->new(
        connection => $orm->connection,
        row_states => DBIx::QuickORM::RowState->new,
    );

    # caches and lookup_value
    {
        my $caches = $lookup->caches;    # 1

        my $ann  = $lookup->store(users => {id => 7, name => 'Ann'});
        my $same = $lookup->lookup_value(users => 'id', 7);             # $ann

        is($caches, 1, "caches");
        ref_is($same, $ann, "lookup_value");
    }

    # begin_root
    {
        $lookup->begin_root;
        my $seen = $lookup->lookup(users => {id => 7});                 # undef: the outside level is hidden
        $lookup->rollback_level;

        is($seen, undef, "the outside level is hidden in a transaction");
    }

    # push_level
    {
        $lookup->begin_root;
        my $ann = $lookup->store(users => {id => 8, name => 'Ann'});
        $lookup->push_level;
        my $found = $lookup->lookup(users => {id => 8});                # $ann
        $lookup->commit_level;
        $lookup->commit_level;

        ref_is($found, $ann, "the parent's entries show in a savepoint");
    }

    # commit_level
    {
        $lookup->begin_root;
        my $cy = $lookup->store(users => {id => 9, name => 'Cy'});
        $lookup->commit_level;
        my $kept = $lookup->lookup(users => {id => 9});                 # $cy, now outside

        ref_is($kept, $cy, "a root commit merges outside");
    }

    # rollback_level
    {
        $lookup->begin_root;
        $lookup->store(users => {id => 10, name => 'Di'});
        $lookup->rollback_level;
        my $gone = $lookup->lookup(users => {id => 10});                # undef

        is($gone, undef, "a rollback discards the level");
    }

    # is_canon
    {
        my $ed   = $lookup->store(users => {id => 11, name => 'Ed'});
        my $copy = {%$ed};
        my $yes  = $lookup->is_canon(users => $ed);                     # 1
        my $no   = $lookup->is_canon(users => $copy);                   # 0

        is([$yes, $no], [1, 0], "is_canon");
    }

    # lookup
    {
        my $fay   = $lookup->store(users => {id => 12, name => 'Fay'});
        my $found = $lookup->lookup(users => {id => 12});                 # $fay

        ref_is($found, $fay, "lookup");
    }

    # ingest_many
    {
        my $rows = $lookup->ingest_many(
            users => [
                {id => 13, name => 'Gus'},
                {id => 14, name => 'Hal'},
            ],
        );

        is([map { $_->{name} } @$rows], ['Gus', 'Hal'], "ingest_many");
    }

    # store
    {
        my $ivy = $lookup->store(users => {id => 15, name => 'Ivy'});
        ref_is($lookup->lookup(users => {id => 15}), $ivy, "store");
    }

    # remove_table
    {
        my $jo = $lookup->store(users => {id => 16, name => 'Jo'});    # held for as long as $jo exists
        $lookup->remove_table('users');
        my $none = $lookup->lookup(users => {id => 16});               # undef

        ok($jo, "the stored row is still held");
        is($none, undef, "remove_table");
    }

    # canon_status
    {
        my $one = $lookup->ingest(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );
        my $two = $lookup->ingest(
            users => {
                id   => 1,
                name => 'Annie',
            },
        );

        my $canon = $lookup->canon_status(users => $two);    # undef
        my $stale = $lookup->canon_status(users => $one);    # {cause => 'replaced'}

        $lookup->begin_root;
        my $before = $lookup->canon_status(users => $two);    # {cause => 'txn'}
        $lookup->rollback_level;

        $lookup->clear('users');
        my $cleared = $lookup->canon_status(users => $two);    # {cause => 'not_cached'}

        is($canon,   undef, "canon");
        is($stale,   {cause => 'replaced'},   "replaced");
        is($before,  {cause => 'txn'},        "from before the transaction");
        is($cleared, {cause => 'not_cached'}, "cleared");
    }

    # ingest
    {
        my $ann = $lookup->ingest(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );

        # the fields present in both hashes match, so the new field is added to the entry
        my $same = $lookup->ingest(
            users => {
                id    => 1,
                name  => 'Ann',
                email => 'ann@example.com',
            },
        );    # $ann, now with an email

        # a field differs, so the read replaces the entry
        my $new = $lookup->ingest(
            users => {
                id    => 1,
                name  => 'Annie',
                email => 'ann@example.com',
            },
        );
        my $stale = $lookup->is_canon(users => $ann);    # 0

        ref_is($same, $ann, "merged");
        is($ann->{email}, 'ann@example.com', "the new field joined");
        ref_is_not($new, $ann, "replaced");
        is($stale, 0, "the replaced hash is not canon");
    }

    # merge_or_replace
    {

        package My::LookupTable::Trusting;
        use parent 'DBIx::QuickORM::LookupTable::Identity';

        # a read of fewer fields keeps the held hash, instead of replacing it
        sub merge_or_replace {
            my ($self, $table, $canon, $data) = @_;
            for my $field (keys %$data) {
                next unless exists $canon->{$field};
                return 'replace' if $self->differ($canon->{$field}, $data->{$field});
            }
            return 'merge';
        }

        package main;

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable::Trusting');

        my $ann = $orm->insert(
            users => {
                name  => 'Ann',
                email => 'ann@example.com',
            },
        );
        my $short = $orm->handle('users')->fields(['id', 'name'])->where({id => $ann->field('id')})->only;
        my $kept  = $ann->is_canon;                                                                          # 1, though the read lacks email (the default would replace it)

        is($kept, 1, "the narrower read kept the held hash");
        ref_is($short->row_data, $ann->row_data, "both rows share it");
    }

    # clear
    {
        $lookup->begin_root;
        my $ann = $lookup->store(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );

        $lookup->push_level;
        $lookup->clear('users');                             # hides the rows held in the levels below
        my $hidden = $lookup->lookup(users => {id => 1});    # undef
        $lookup->rollback_level;

        my $back = $lookup->lookup(users => {id => 1});      # $ann
        $lookup->commit_level;

        is($hidden, undef, "cleared in the savepoint");
        ref_is($back, $ann, "back after its rollback");
    }

    # forget
    {
        my $ann = $lookup->store(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );

        $lookup->begin_root;
        $lookup->clear(users => {id => 1});    # the outside level keeps it
        $lookup->rollback_level;
        my $kept = $lookup->is_canon(users => $ann);    # 1

        $lookup->begin_root;
        $lookup->forget(users => {id => 1});            # the outside level drops it at once
        $lookup->rollback_level;
        my $lost = $lookup->is_canon(users => $ann);    # 0

        is($kept, 1, "clear leaves the outside level");
        is($lost, 0, "forget does not");
    }

    # update_entry
    {
        my $old = $lookup->store(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );
        my $new = $lookup->update_entry(
            users => {id => 1},
            $old,
            {
                id   => 2,
                name => 'Ann',
            },
        );

        my $was = $lookup->lookup(users => {id => 1});    # undef: the old key is gone
        my $now = $lookup->lookup(users => {id => 2});    # $new

        is($was, undef, "the old key is gone");
        ref_is($now, $new, "the new key holds the new row data");
    }

    # clear_txn_levels
    {
        $lookup->begin_root;
        my $ann = $lookup->store(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );

        $lookup->clear_txn_levels;                         # the outcome is unknown
        my $held = $lookup->lookup(users => {id => 1});    # undef
        $lookup->rollback_level;                           # the level is still there to end

        is($held,                    undef, "emptied");
        is(scalar @{$lookup->stack}, 1,     "back to the outside level");
    }

    # gone
    {
        my $ann = $lookup->store(
            users => {
                id   => 1,
                name => 'Ann',
            },
        );
        $lookup->gone(users => {id => 1});

        my $held  = $lookup->lookup(users => {id => 1});      # undef
        my $state = DBIx::QuickORM::RowState->state($ann);    # 'deleted'

        is($held,  undef,     "forgotten");
        is($state, 'deleted', "marked deleted");
    }
};

done_testing;
