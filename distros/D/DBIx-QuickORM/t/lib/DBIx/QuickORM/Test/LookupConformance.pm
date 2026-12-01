package DBIx::QuickORM::Test::LookupConformance;
use strict;
use warnings;

use Test2::V0;

use DBIx::QuickORM::Map;
use DBIx::QuickORM::RowState;

use Exporter qw/import/;
our @EXPORT = qw/lookup_conformance/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::LookupConformance - Check a lookup table class against the role's contract.

=head1 DESCRIPTION

C<lookup_conformance($class)> runs subtests that hold for every
L<DBIx::QuickORM::Role::LookupTable> implementation, whatever it decides is
canonical: what it returns, how C<is_canon> and C<canon_status> agree, that
C<caches> matches C<lookup>, that the transaction events nest, and that the
connection is held weakly. Each implementation's unit test runs it, and adds
the behavior its own policy promises.

The class is built with C<< connection => $conn >> only, from a stand-in
connection that gives the settings the base class takes from it.

=head1 SYNOPSIS

    use DBIx::QuickORM::Test::LookupConformance;

    lookup_conformance('DBIx::QuickORM::LookupTable::Identity');

=head1 EXPORTS

=over 4

=item lookup_conformance($class)

=back

=cut

my $MAP = DBIx::QuickORM::Map->new(tables => {users => {pk => ['id'], fields => {id => {}, name => {}}}});

{

    package DBIx::QuickORM::Test::LookupConformance::Connection;
    sub new          { bless {row_states => DBIx::QuickORM::RowState->new}, shift }
    sub db_map       { $MAP }
    sub retain_cache { 0 }
    sub debug        { undef }
    sub row_states   { $_[0]->{row_states} }
}

sub lookup_conformance {
    my ($class) = @_;

    subtest "$class conforms" => sub {
        ok($class->DOES('DBIx::QuickORM::Role::LookupTable'), "It composes the role");
        ok(defined($class->caches),                           "caches can be asked of the class");

        my $conn   = DBIx::QuickORM::Test::LookupConformance::Connection->new;
        my $lookup = $class->new(connection => $conn);

        subtest returns => sub {
            my $read = {id => 1, name => 'a'};
            my $got  = $lookup->ingest(users => {%$read});
            is($got, $read, "ingest returns the row's data");

            my $many = $lookup->ingest_many(users => [{id => 2, name => 'b'}, {id => 3, name => 'c'}]);
            is($many, [{id => 2, name => 'b'}, {id => 3, name => 'c'}], "ingest_many returns each row's data, in order");

            my $stored = $lookup->store(users => {id => 4, name => 'd'});
            is($stored, {id => 4, name => 'd'}, "store returns the row's data");

            my $updated = $lookup->update_entry(users => {id => 4}, $stored, {id => 4, name => 'e'});
            is($updated, {id => 4, name => 'e'}, "update_entry returns the new data");
        };

        subtest canon => sub {
            my $agree = sub {
                my ($where, @hashes) = @_;
                for my $data (@hashes) {
                    my $canon  = $lookup->is_canon(users => $data) ? 1 : 0;
                    my $status = $lookup->canon_status(users => $data);
                    is(!$status ? 1 : 0, $canon, "canon_status agrees with is_canon for id $data->{id} $where");
                    like($lookup->canon_reason($status), qr/\S/, "and canon_reason explains it") if $status;
                }
            };

            my @hashes  = ($lookup->ingest(users => {id => 5, name => 'x'}), {id => 5, name => 'x'}, {id => 6});
            my $deleted = $lookup->store(users => {id => 11});
            $conn->row_states->mark_deleted($deleted);    # as the Connection does for a row found gone
            $lookup->gone(users => {id => 11});
            my $vivified = {id => 12};
            DBIx::QuickORM::RowState->mark_vivified($vivified);
            my $marked = $lookup->store(users => {id => 13});
            $conn->row_states->mark_deleted($marked);     # marked deleted while the lookup table may still hold it
            push @hashes => $deleted, $vivified, $marked;
            $agree->('outside a transaction', @hashes);

            $lookup->begin_root;
            push @hashes => $lookup->ingest(users => {id => 7, name => 'y'}), $lookup->store(users => {id => 8});
            $lookup->push_level;
            push @hashes => $lookup->store(users => {id => 9});
            $agree->('in a savepoint', @hashes);

            $lookup->clear_txn_levels;
            $agree->('after an unknown outcome', @hashes);
            $lookup->rollback_level;
            $lookup->rollback_level;
            $agree->('after the rollbacks', @hashes);
        };

        subtest caches => sub {
            my $data  = $lookup->store(users => {id => 10, name => 'z'});
            my $found = $lookup->lookup(users => {id => 10});
            if ($class->caches) {
                ref_is($found,                                   $data, "A lookup table that caches finds a stored row");
                ref_is($lookup->lookup_value(users => id => 10), $data, "by a plain value too");
            }
            else {
                is($found,                                   undef, "A lookup table that does not cache finds nothing");
                is($lookup->lookup_value(users => id => 10), undef, "by a plain value either");
            }
        };

        subtest levels => sub {
            ok(
                lives {
                    $lookup->begin_root;
                    $lookup->push_level;
                    $lookup->push_level;
                    $lookup->commit_level;
                    $lookup->clear_txn_levels;
                    $lookup->rollback_level;
                    $lookup->rollback_level;
                    $lookup->begin_root;
                    $lookup->commit_level;
                },
                "Transaction events nest, and an unknown outcome keeps the levels",
            );
            ok(
                lives {
                    $lookup->gone(users => {id => 1});
                    $lookup->forget(users => {id => 2});
                    $lookup->forget('users');
                    $lookup->clear(users => {id => 3});
                    $lookup->clear('users');
                    $lookup->clear;
                    $lookup->forget;
                    $lookup->remove_table('users');
                },
                "Dropping rows, tables, and everything works",
            );
        };

        subtest weak_connection => sub {
            skip_all "it does not expose its connection" unless $lookup->can('connection');
            my $other = $class->new(connection => DBIx::QuickORM::Test::LookupConformance::Connection->new);
            is($other->connection, undef, "The connection is held weakly");
        };

        ok(!$lookup->differ('a', 'a') && $lookup->differ('a', 'b'), "differ tells values apart");
    };
}

1;
