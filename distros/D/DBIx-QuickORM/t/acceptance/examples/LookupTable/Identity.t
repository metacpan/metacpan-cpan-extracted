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

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    my $orm = DBIx::QuickORM->new(credentials => \%credentials);

    # SYNOPSIS
    {
        # one of its own, with its own row state, apart from the ORM's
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

        $lookup->begin_root;                               # a transaction
        my $held = $lookup->lookup(users => {id => 1});    # undef: it never reads the outside level

        $lookup->push_level;                               # a savepoint
        my $robert = $lookup->store(
            users => {
                id   => 1,
                name => 'Robert',
            },
        );
        $lookup->commit_level;                             # savepoint commit
        $lookup->commit_level;                             # root commit

        my $now = $lookup->lookup(users => {id => 1});     # $robert
        my $old = $lookup->is_canon(users => $bob);        # 0

        is($canon, 1,     "ingest made it canon");
        is($held,  undef, "the outside level is not read in a transaction");
        ref_is($now, $robert, "the commits brought the write outside");
        is($old, 0, "the old hash is no longer canon");
    }

    my $lookup = DBIx::QuickORM::LookupTable::Identity->new(
        connection => $orm->connection,
        row_states => DBIx::QuickORM::RowState->new,
    );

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

        # it agrees on every field both hold: the read's new field joins the entry
        my $same = $lookup->ingest(
            users => {
                id    => 1,
                name  => 'Ann',
                email => 'ann@example.com',
            },
        );    # $ann, now with an email

        # a field differs: the read replaces the entry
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
        my $default = $orm;

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable::Trusting');

        my $ann = $orm->insert(
            users => {
                name  => 'Ann',
                email => 'ann@example.com',
            },
        );
        my $short = $orm->handle('users')
            ->fields(['id', 'name'])
            ->where({id => $ann->field('id')})
            ->only;
        my $kept = $ann->is_canon;    # 1, though the read lacks email (the default would replace it)

        is($kept, 1, "the narrower read kept the held hash");
        ref_is($short->row_data, $ann->row_data, "both rows share it");

        my $bob    = $default->insert(users => {name => 'Bob'});
        my $narrow = $default->handle('users')    # held, so its row data stays the entry
            ->fields(['id', 'name'])
            ->where({id => $bob->field('id')})
            ->only;
        is($default->canon_status(users => $bob), {cause => 'replaced'}, "the default lookup table replaces it");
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
        $lookup->clear('users');                             # hides the rows the levels below hold
        my $hidden = $lookup->lookup(users => {id => 1});    # undef
        $lookup->rollback_level;

        my $back = $lookup->lookup(users => {id => 1});    # $ann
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

        is($held, undef, "emptied");
        is(scalar @{$lookup->stack}, 1, "back to the outside level");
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
