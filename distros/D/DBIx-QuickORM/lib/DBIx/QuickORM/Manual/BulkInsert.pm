package DBIx::QuickORM::Manual::BulkInsert;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::BulkInsert - Inserting many rows at once, by example.

=head1 DESCRIPTION

C<insert_many()> inserts many rows in as few statements as the database
allows, all or nothing. C<insert_many_fk()> inserts many rows that all point at
the same row (L<DBIx::QuickORM::Manual::ForeignKeys/"INSERTING LINKED ROWS">).
C<upsert_many()> writes many rows by a unique key
(L<DBIx::QuickORM::Manual::Upsert/"UPSERTING MANY ROWS">).

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 INSERTING MANY ROWS

=for highlighter language=perl

    # in void context the rows go in, and nothing is read back
    $orm->insert_many(users => [{name => 'Ann'}, {name => 'Bob'}]);

    # the same, on a table handle
    $orm->handle('users')->insert_many([{name => 'Cy'}, {name => 'Di'}]);

    # how many rows went in
    my $count = $orm->insert_many(
        users => [{name => 'Eve'}, {name => 'Fay'}],
        count => 1,
    );    # 2

These calls work on every database. The next two return the new rows, whose
keys the database generates. They need a database with C<RETURNING>, such as
PostgreSQL, SQLite, or MariaDB
(L<DBIx::QuickORM::Manual::ReadBack/READING THE ROW BACK>):

    # an arrayref of row objects
    my $users = $orm->insert_many(
        users     => [{name => 'Gus'}, {name => 'Hal'}],
        read_back => 'full',
    );
    my $id = $users->[0]->field('id');

    # hashrefs instead of row objects
    my $data = $orm->insert_many(
        users     => [{name => 'Ida'}],
        data      => 1,
        read_back => 'full',
    );

If you leave out C<< read_back => 'full' >>, these two calls work but warn,
because they would croak on a database without C<RETURNING>. If you use only
databases with C<RETURNING>, set C<read_back> to C<'full'> for the whole ORM
(L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>). On the other
databases, give every row its primary key
(L</GETTING ROWS BACK ON A DATABASE WITHOUT RETURNING>).

B<NOTES:>

=over 4

=item 1.

The last statement of a C<txn()> block is not in void context, because C<txn()> returns its value. If that statement is an C<insert_many()>, pass C<< count => 1 >>, or end the block with C<1;>.

=item 2.

Every row must have the same field names.

=item 3.

Each value is deflated by its field's type. If you leave out a key whose type generates values, such as a UUID key, the type generates a value for each row (L<DBIx::QuickORM::Manual::Keys/"GENERATED KEYS">).

=item 4.

The new rows hold the table's default fields plus the fields written. With C<< count => 1 >>, and in void context, no row goes into the row cache.

=item 5.

C<insert_many()> returns an arrayref in list context too.

=item 6.

If a trigger skips a row, or writes it to another table, the returned list can leave the row out. On a PostgreSQL table that a trigger partitions, the list is empty although all rows are stored (L<DBIx::QuickORM::Manual::ReadBack/INSERTS THAT REPORT NO ROW>).

=back

L<DBIx::QuickORM::Manual::Optimizations/WRITING> compares C<insert_many()> with calling C<insert()> in a loop.

=head1 ALL OR NOTHING

A long list of rows does not fit in one statement, so C<insert_many()> splits
it into several. If any of those statements fails, none of the rows go in,
not even the rows of the statements that already ran. In this example the
last row repeats an email, so the second statement fails and the first one is
undone too.

    # more binds than one statement holds, so this takes two statements
    my @many = map { {name => "User $_", email => "user$_\@example.com"} } 1 .. 40_000;

    $many[-1]->{email} = 'user1@example.com';    # a duplicate, in the last row

    # this fails, and no row goes in, not even from the first statement
    my $ok = eval { $orm->insert_many(users => \@many); 1 };

    my $count = $orm->handle('users')->count;    # the same as before the call

B<NOTES:>

=over 4

=item 1.

Each statement holds as many rows as the dialect's bind limit allows. C<bind_limit()> on the dialect returns that limit, which is 65535 binds on PostgreSQL (L<DBIx::QuickORM::Manual::Dialects/"BULK INSERTS">).

=item 2.

On MySQL and MariaDB a statement also ends before its values pass half the server's C<max_allowed_packet>. If a row is too big to share a statement, it goes alone, and if it is bigger than the packet the database refuses it.

=item 3.

If the rows take several statements, those statements run in a transaction of their own.

=item 4.

Inside your transaction, C<insert_many()> takes a savepoint, so a failure undoes only the rows it inserted.

=item 5.

DuckDB and Exasol have no savepoints, so a failure inside your transaction is not undone there. Roll the transaction back.

=back

=head1 INSERTING WITHOUT A SAVEPOINT

    my $ok = eval {
        $orm->txn(sub {
            $orm->insert_many(
                users     => [{name => 'Jo'}, {name => 'Kim'}],
                savepoint => 0,
            );
            $orm->insert_many(
                users     => [{name => 'Lu'}, {name => 'Mo'}],
                savepoint => 0,
            );
            1;    # otherwise the second insert_many() returns its rows
        });
    };

With C<< savepoint => 0 >>, C<insert_many()> sends the statements inside your
transaction without a savepoint around them. That saves two statements per call (C<SAVEPOINT> and
C<RELEASE SAVEPOINT>) when you insert in many calls.

B<NOTES:>

=over 4

=item 1.

Use it only when a failure rolls back the whole transaction. In the example above, the C<txn()> block rolls back when it dies. Without the savepoint, a failed call can leave some of its rows in the transaction, and PostgreSQL aborts the transaction.

=item 2.

Outside a transaction, C<< savepoint => 0 >> has no effect.

=back

=head1 GETTING ROWS BACK ON A DATABASE WITHOUT RETURNING

    # every row carries its whole primary key
    my $rows = $orm->insert_many(
        users => [
            {id => 1, name => 'A'},
            {id => 2, name => 'B'},
        ],
    );

    my $name = $rows->[0]->field('name');    # already fetched, so no query is sent

MySQL, Oracle, Exasol, and SQL Server tables with triggers cannot return
inserted rows. There the ORM reads the rows back by their keys, in the insert's
own transaction.

B<NOTES:>

=over 4

=item 1.

If a row lacks part of its primary key, or the table has no primary key, C<insert_many()> croaks before anything is sent. A key generated by its type, such as a UUID key, counts as given.

=item 2.

C<< count => 1 >> and void context work without keys.

=item 3.

With C<< read_back => 'off' >> you can leave the keys out. The rows are written, but each returned row whose key you left out has no primary key (L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY>).

=back

=cut

1;

__END__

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
