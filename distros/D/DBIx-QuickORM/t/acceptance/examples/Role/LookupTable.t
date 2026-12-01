# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/LookupTable.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any example
# has no copy in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# SYNOPSIS
package My::LookupTable;    # no cache: every row canonical unless deleted or not in the database
use parent 'DBIx::QuickORM::LookupTable';
use Role::Tiny::With;

use DBIx::QuickORM::RowState;

sub caches { 0 }            # so lookup finds nothing, and cache options always miss
sub lookup { undef }

# reads and writes keep the row data they are given
sub ingest       { my ($self, $table, $data) = @_; $data }
sub ingest_many  { my ($self, $table, $rows) = @_; $rows }
sub store        { my ($self, $table, $data) = @_; $data }
sub update_entry { my ($self, $table, $old_pk, $old, $data) = @_; $data }

sub canon_status {
    my ($self, $table, $data) = @_;
    my $state = DBIx::QuickORM::RowState->state($data) or return undef;
    return {cause => $state eq 'deleted' ? 'deleted' : 'not_in_db'};
}

sub is_canon { my ($self, $table, $data) = @_; $self->canon_status($table, $data) ? 0 : 1 }

# nothing held: nothing to drop, and no transaction levels to keep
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

BEGIN { $INC{'My/LookupTable.pm'} = __FILE__ }    # defined above, not in a file of its own

package My::LookupTable::Replica;
use parent 'My::LookupTable';

# its canon_status (not shown) gives a 'replica' cause of its own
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

    {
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
    my $id     = $orm->insert(users => {name => 'Ann'})->field('id');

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

        # what the ORM's clear_cache calls
        $orm->clear_cache(users => $id);    # $lookup->forget(users => {id => $id})
        $orm->clear_cache('users');         # $lookup->forget('users')
        $orm->clear_cache;                  # $lookup->forget

        is(\@calls, [['users', {id => $id}], ['users'], []], "clear_cache calls forget");
        is($lookup->lookup(users => {id => $id}), undef, "forgotten");
    }

    # lookup_value
    {
        my $ann  = $orm->find(users => $id);
        my $data = $lookup->lookup_value(users => 'id', $id);    # as lookup(users => {id => $id})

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
