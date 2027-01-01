package DBIx::QuickORM::Manual::RowData;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::RowData - The plain hashref behind every row.

=head1 DESCRIPTION

Row data is a plain hashref of field names to values. Every row object holds
one, and most C<$orm> methods accept the hashref in place of a row object. Use
it when you want rows without objects, for speed or to pass them to other code.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 FIELDS IN ROW DATA

=for highlighter language=perl

    my $id = $orm->insert(users => {name => 'Ann'})->field('id');    # no email

    my $all  = $orm->handle('users')->data_only->where({id => $id})->only;
    my $some = $orm->handle('users')->data_only->fields(['id', 'name'])->where({id => $id})->only;

    # $all:  {id => 1, uuid => undef, name => 'Ann', email => undef, prefs => undef, created => '...'}
    # $some: {id => 1, name => 'Ann'}

=over 4

=item * If a field is missing from the hash, it was not fetched, such as C<email> in C<$some>.

=item * If a field is in the hash and undef, its value in the database is NULL, such as C<email> in C<$all>.

=item * Each value is as the database returned it. Nothing is inflated.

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

    my $same = $orm->find(users => $id, data => 1, canonical => 1) == $data;    # true: the same hash
    my $copy = $orm->find(users => $id, data => 1);                              # a copy
    $copy->{name} = 'Changed';                                                   # does not change $data

    $user->update({name => 'Ann B'});
    my $new = $user->row_data;    # a new hash. The name in $data is still 'Ann'

B<NOTES:>

=over 4

=item 1.

Never change the hash returned by C<row_data()> or by C<< canonical => 1 >>. The row cache and the other row objects of the same row share it. Change a row with C<update()>.

=item 2.

C<update()> puts a new hash in the row object and leaves the old hash as it was. A row object that still holds the old hash is no longer canonical (L<DBIx::QuickORM::Manual::Caching>).

=back

=head1 DELETED AND ROLLED-BACK ROW DATA

The ORM remembers that a row was deleted. With the C<Scoped> lookup table, it
also remembers in which transaction the row data was read. It keeps this
outside the hash, so the hash holds only fields. For the other things that the
ORM remembers about a row, see L<DBIx::QuickORM::Manual::Glossary/row state>.

    my $row  = $orm->insert(users => {name => 'Gone'});
    my $data = $row->row_data;

    $orm->delete_row(users => $data);
    my $gone = $row->was_deleted;    # 1, because $row holds the same hash
    my @keys = sort keys %$data;     # only the fields

    my $scoped = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
    my $txn    = $scoped->txn;
    my $read   = $scoped->find(users => $other_id, data => 1);
    $txn->rollback;

    # croaks, because $read is from the transaction that rolled back
    my $ok = eval { $scoped->update_row(users => $read, {name => 'X'}); 1 };

With C<debug> on, the ORM also remembers which call made row data out of date,
and the error includes that call.

=head1 ROW DATA IN PLACE OF ROWS

    my $data = $orm->find(users => $id, data => 1, canonical => 1);    # not a copy, so that update_row() accepts it

    my $ok    = $orm->is_canon(users => $data);
    my @posts = $orm->follow_fk(users => $data, 'posts')->all;
    my $post  = $orm->insert_fk(users => $data, posts => {title => 'Hi'});
    my $row   = $orm->update_row(users => $data, {name => 'Ann C'});    # a row, with new data

    $orm->delete_row(posts => $post->row_data);

B<NOTES:>

=over 4

=item 1.

With the default lookup table, C<Identity>, C<update_row()> and C<delete_row()> croak if you pass a copy of the row data, such as the one from C<< data => 1 >> alone. Pass C<< canonical => 1 >> to C<find()>, as above, or C<< enforce_canon => 0 >> to the write. C<cas_update()> accepts a copy.

=item 2.

With the lookup tables C<Scoped> and C<Unchecked>, C<update_row()> and C<delete_row()> accept a copy too (L<DBIx::QuickORM::Manual::Caching/"LOOKUP TABLES">).

=item 3.

If the documentation of a C<$orm> method has C<$row_or_data>, you can pass a row object or row data.

=item 4.

C<update_row()>, C<insert_fk()>, and C<insert_many_fk()> return row objects, even if you passed row data. Pass C<< data => 1 >> to get row data.

=item 5.

Row data holds every value as the database stores it. If the key has a type of your own that also converts plain values, pass C<< raw => 1 >> with row data. Otherwise the type converts the key a second time, and the method finds no row. A row object needs no option.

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
