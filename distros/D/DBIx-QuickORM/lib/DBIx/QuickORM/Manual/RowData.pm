package DBIx::QuickORM::Manual::RowData;
use strict;
use warnings;

our $VERSION = '0.000038';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::RowData - The plain hashref behind every row.

=head1 DESCRIPTION

Row data is the hashref of field names to values that the ORM keeps for each
row. It is not a class. Row objects hold it, the cache shares it, and most
C<$orm> methods take it in place of a row.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 WHAT ROW DATA HOLDS

=for highlighter language=perl

    my $id = $orm->insert(users => {name => 'Ann'})->field('id');    # no email

    my $all  = $orm->handle('users')->data_only->where({id => $id})->only;
    my $some = $orm->handle('users')->data_only->fields(['id', 'name'])->where({id => $id})->only;

    # $all:  {id => 1, uuid => '...', name => 'Ann', email => undef, prefs => undef, created => '...'}
    # $some: {id => 1, name => 'Ann'}

B<How the hash is interpreted:>

=over 4

=item * If a field is missing from the hash, it was not fetched, like C<email> in C<$some>.

=item * If a field is in the hash but undef, it was fetched and its value is NULL, like C<email> in C<$all>.

=item * Each value is as the database sent it, not inflated.

=back

B<NOTES:>

=over 4

=item 1.

The query always fetches the primary key, whatever fields you pass to C<fields()>.

=item 2.

To get row data instead of rows, pass C<< data => 1 >>, call C<data_only()>, or set C<row_class> to undef.

=item 3.

C<< data => 1 >> and C<data_only()> return shallow copies, which you may change.

=back

=head1 ROW DATA IN A ROW OBJECT

    my $user = $orm->find(users => $id);
    my $data = $user->row_data;

    my $same = $orm->find(users => $id, data => 1, canonical => 1) == $data;    # true: the cached copy
    my $copy = $orm->find(users => $id, data => 1);                              # a copy of it
    $copy->{name} = 'Changed';                                                   # $data still says 'Ann'

    $user->update({name => 'Ann B'});
    my $new = $user->row_data;    # a new hash: $data still says 'Ann'

B<NOTES:>

=over 4

=item 1.

Treat the hash a row holds as read-only. Change a row with C<update()>.

=item 2.

With C<< canonical => 1 >> you get the hash shared by the cache and the row objects, not a copy. Never change it.

=item 3.

When a row is written, the ORM replaces its hash instead of changing it. Rows still holding the old hash are no longer canonical.

=item 4.

The cache keeps one hash per table and primary key, so rows read from the same database row share it.

=back

For more details see L<DBIx::QuickORM::Manual::Caching>.

=head1 WHAT THE ORM KEEPS ABOUT A HASH

The ORM keeps facts about each row data hash in internal fieldhashes, with
the hash itself as the key. Nothing is stored in the hash, so it holds only
fields.

    my $row  = $orm->insert(users => {name => 'Gone'});
    my $data = $row->row_data;

    $orm->delete_row(users => $data);    # marks the hash
    my $gone = $row->was_deleted;        # 1: the row reads its hash's mark
    my @keys = sort keys %$data;         # the fields only: no mark inside

    my $scoped = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $txn    = $scoped->txn;
    my $read   = $scoped->find(users => $other_id, data => 1);    # tagged with this transaction
    $txn->rollback;

    my $ok = eval { $scoped->update_row(users => $read, {name => 'X'}); 1 };    # croaks: read in a rolled back transaction

B<NOTES:>

=over 4

=item 1.

The ORM records whether the hash was deleted or is not inserted yet. With the C<Scoped> lookup table, it also records the transaction the hash was read in. With C<debug> on, it records the call that made the hash stop being canonical.

=item 2.

A fieldhash entry is freed along with its hash, so nothing leaks.

=back

=head1 ROW DATA IN PLACE OF ROWS

    my $data = $orm->find(users => $id, data => 1, canonical => 1);    # the cache's own hash

    my $ok    = $orm->is_canon(users => $data);
    my @posts = $orm->follow_fk(users => $data, 'posts')->all;
    my $post  = $orm->insert_fk(users => $data, posts => {title => 'Hi'});
    my $row   = $orm->update_row(users => $data, {name => 'Ann C'});    # a row, with new data

    $orm->delete_row(posts => $post->row_data);

B<NOTES:>

=over 4

=item 1.

Where a C<$orm> method is documented with C<$row_or_data>, you can pass a row object or a row data hashref.

=item 2.

C<update_row()>, C<insert_fk()>, and C<insert_many_fk()> return row objects whether you gave them a row or row data. Pass C<< data => 1 >> to get row data back.

=item 3.

No row object is needed, so code holding only hashes can still update, delete, and follow keys.

=item 4.

The example passes C<< canonical => 1 >> because C<update_row()> and C<delete_row()> need the cache's own hash. If given a copy from C<< data => 1 >> alone, they croak under C<enforce_canon>.

=back

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
