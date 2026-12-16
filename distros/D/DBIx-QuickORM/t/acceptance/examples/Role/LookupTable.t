# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/LookupTable.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any example
# has no copy in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

BEGIN { $INC{'My/LookupTable.pm'} = __FILE__ }    # defined below, not in a file of its own

package My::LookupTable::Replica;
use parent 'My::LookupTable';

# canon_status() (not shown) gives a 'replica' cause of its own
sub canon_reason {
    my ($self, $status) = @_;
    return 'it was read from a replica.' if $status->{cause} eq 'replica';
    return $self->DBIx::QuickORM::Role::LookupTable::canon_reason($status);
}

package main;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    {

        package My::LookupTable;    # no cache, and every row is canonical unless deleted or not in the database
        use parent 'DBIx::QuickORM::LookupTable';
        use Role::Tiny::With;

        use DBIx::QuickORM::RowState;

        sub caches { 0 }            # so lookup() finds nothing and cache options always miss
        sub lookup { undef }

        # reads and writes keep the row data they are given
        sub ingest       { my ($self, $table, $data) = @_; $data }
        sub ingest_many  { my ($self, $table, $rows) = @_; $rows }
        sub store        { my ($self, $table, $data) = @_; $data }
        sub update_entry { my ($self, $table, $old_pk, $old, $data) = @_; $data }

        sub canon_status {
            my ($self, $table, $data) = @_;
            my $state = DBIx::QuickORM::RowState->state($data) or return undef;
            my $gone = $state eq 'vivified' || (DBIx::QuickORM::RowState->rolled_back($data) // '') eq 'inserted';
            return {cause => $gone ? 'not_in_db' : $state};
        }

        sub is_canon { my ($self, $table, $data) = @_; $self->canon_status($table, $data) ? 0 : 1 }

        # it holds nothing, so there is nothing to drop and no transaction level to track
        sub gone             { }
        sub forget           { }
        sub clear            { }
        sub remove_table     { }
        sub begin_root       { }
        sub push_level       { }
        sub commit_level     { }
        sub rollback_level   { }
        sub clear_txn_levels { }

        with 'DBIx::QuickORM::Role::LookupTable';

        package main;

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable');

        my $ann = $orm->insert(users => {name => 'Ann'});
        my $one = $orm->find(users => $ann->field('id'));    # new row data, canonical too

        $ann->delete;
        my $status = $orm->canon_status(users => $ann);      # {cause => 'deleted'}

        ref_is_not($one->row_data, $ann->row_data, "find read new row data");
        ok($one->is_canon, "canonical too");
        is($status, {cause => 'deleted'}, "deleted rows are not canonical");
    }

    my $orm    = DBIx::QuickORM->new(credentials => \%credentials);
    my $lookup = $orm->connection->lookup;
    my $ann    = $orm->insert(users => {name => 'Ann'});
    my $id     = $ann->field('id');

    # caches
    {
        my $caches = $lookup->caches;    # 1
        is($caches, 1, "the default caches");
    }

    # is_canon and canon_status
    {
        my $ok     = $lookup->is_canon(users => $ann->row_data);        # 1
        my $status = $lookup->canon_status(users => $ann->row_data);    # undef
        is([$ok, $status], [1, undef], "canonical");
    }

    # ingest, ingest_many, store, update_entry, lookup, gone, clear
    {
        my $data = $lookup->ingest(users => {id => 1, name => 'Ann'});
        my $rows = $lookup->ingest_many(
            users => [
                {id => 1, name => 'Ann'},
                {id => 2, name => 'Bo'},
            ],
        );
        my $cy   = $lookup->store(users => {id => 3, name => 'Cy'});
        my $new  = $lookup->update_entry(
            users => {id => 3},
            $cy,
            {
                id   => 4,
                name => 'Cy',
            },
        );
        my $held = $lookup->lookup(users => {id => 4});                                                  # $new
        ref_is($held,      $new,  "the updated entry");
        ref_is($rows->[0], $data, "ingest_many gives the held hash");

        $lookup->gone(users => {id => 4});
        is($lookup->lookup(users => {id => 4}), undef, "gone");

        $lookup->clear('users');
        is($lookup->lookup(users => {id => 2}), undef, "cleared");
    }

    # forget
    {
        my $ann = $orm->find(users => $id);
        ok($lookup->lookup(users => {id => $id}), "held");

        my @calls;
        my $mock = mock 'DBIx::QuickORM::LookupTable::Identity' => (
            around => [
                forget => sub {
                    my $orig = shift;
                    push @calls => [@_[1 .. $#_]];
                    return $orig->(@_);
                },
            ],
        );

        # what clear_cache() on the ORM calls
        $orm->clear_cache(users => $id);    # $lookup->forget(users => {id => $id})
        $orm->clear_cache('users');         # $lookup->forget('users')
        $orm->clear_cache;                  # $lookup->forget

        is(\@calls,                               [['users', {id => $id}], ['users'], []], "clear_cache calls forget");
        is($lookup->lookup(users => {id => $id}), undef,                                   "forgotten");
    }

    # remove_table
    {
        my @calls;
        my $mock = mock 'DBIx::QuickORM::LookupTable::Identity' => (
            before => [remove_table => sub { push @calls => $_[1] }],
        );

        my $temp = $orm->temp_view($orm->handle('posts'));
        $temp->drop;    # calls $lookup->remove_table($temp->name)

        is(\@calls, [$temp->name], "dropping a temporary view calls remove_table");
    }

    # transaction events
    {
        my @calls;
        my $mock = mock 'DBIx::QuickORM::LookupTable::Identity';
        for my $m (qw/begin_root push_level commit_level rollback_level/) {
            $mock->before($m => sub { push @calls => $m });
        }

        my $txn = $orm->txn;    # begin_root
        my $sp  = $orm->txn;    # push_level
        $sp->commit;            # commit_level
        $txn->rollback;         # rollback_level

        is(\@calls, [qw/begin_root push_level commit_level rollback_level/], "the transaction events");
    }

    # clear_txn_levels
    {
        my $txn = $orm->txn;
        $orm->insert(users => {name => 'Ann'});
        $lookup->clear_txn_levels;    # nothing cached inside $txn stays

        pass("clear_txn_levels runs inside a transaction");
        $txn->rollback;
    }

    # lookup_value
    {
        my $ann  = $orm->find(users => $id);
        my $data = $lookup->lookup_value(users => 'id', $id);    # the canonical row data for this id, or undef

        ref_is($data, $ann->row_data, "the canonical row data");
    }

    # differ
    {
        my $same  = $lookup->differ('1',   1);                   # 0: equal as strings
        my $null  = $lookup->differ(undef, undef);               # 0: NULL equals only NULL
        my $empty = $lookup->differ(undef, '');                  # 1

        is($same,  0, "equal as strings");
        is($null,  0, "NULL equals NULL");
        is($empty, 1, "NULL differs from the empty string");
    }

    # canon_reason
    {
        my $text = $lookup->canon_reason({cause => 'deleted'});
        # 'the row was deleted. Construct the ORM with debug => 1 to record which call did it.'

        is($text, 'the row was deleted. Construct the ORM with debug => 1 to record which call did it.', "the default reasons");

        my $replica = DBIx::QuickORM->new(credentials => \%credentials, lookup => '+My::LookupTable::Replica');
        is($replica->connection->lookup->canon_reason({cause => 'replica'}), 'it was read from a replica.', "a cause of its own");
        is($replica->connection->lookup->canon_reason({cause => 'deleted'}), $text,                         "and the rest");
    }
};

done_testing;
