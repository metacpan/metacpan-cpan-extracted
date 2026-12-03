package DBIx::QuickORM::Manual::Aggregates;
use strict;
use warnings;

our $VERSION = '0.000034';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Aggregates - Group, count, and compute fields, by example.

=head1 DESCRIPTION

Counting rows, grouping them, and selecting computed fields with a handle.
Grouped and computed rows are L<DBIx::QuickORM::AggregateRow> objects.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 COUNTING

=for highlighter language=perl

    my $total = $orm->handle('posts')->count;                                 # SELECT COUNT(*)
    my $mine  = $orm->handle('posts')->where({user_id => $ann_id})->count;    # SELECT COUNT(*) with the WHERE clause

=head1 GROUPING

    use DBIx::QuickORM::Value qw/sql/;

    my @per_user = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
            views   => [sum => 'views'],
        })
        ->order_by('user_id')
        ->all;

    for my $stat (@per_user) {
        my $posts = $stat->field('posts');
        my ($user_id, $views) = $stat->fields(qw/user_id views/);
        my $user = $stat->follow_fk('users')->only;    # user_id keeps its foreign key
    }

    # without group_by, the whole table is one group
    my $all = $orm->handle('posts')->fields({
        posts => [count => '*'],
        top   => [max => 'views'],
    })->only;

    # group_by alone selects the grouped fields
    my @statuses = $orm->handle('posts')->group_by('status')->order_by('status')->all;

    # group by several fields
    my @per_status = $orm->handle('posts')
        ->group_by('user_id', 'status')
        ->fields({
            user_id => 'user_id',
            status  => 'status',
            posts   => [count => '*'],
        })
        ->order_by(['user_id', 'status'])
        ->all;

B<NOTES:>

=over 4

=item 1.

C<count()> croaks if the handle is grouped. Select C<< [count => '*'] >> to count each group.

=item 2.

Aggregate rows have no primary key, so C<update()>, C<delete()>, and C<refresh()> croak on them.

=back

=head1 HAVING

    my @busy = $orm->handle('posts')
        ->where({views => {'>' => 0}})    # filters rows, before grouping
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
        })
        ->having({posts => {'>' => 1}})    # filters groups
        ->all;

    my @later = $orm->handle('posts')
        ->group_by('user_id')
        ->having({user_id => {'>' => 1}})    # filter on a grouped field
        ->all;

    my @two = $orm->handle('posts')
        ->group_by('user_id')
        ->having(sql('COUNT(*) > ?', 1))    # your own SQL, with binds
        ->all;

B<NOTES:>

=over 4

=item 1.

C<having()> croaks unless the handle has C<group_by()> or computed fields.

=item 2.

You can name a computed field in C<having()> on every database. Where the database cannot use the name, the ORM writes the field's SQL in its place.

=item 3.

SQLite sends binds as text, which never equals a count. Write the number into the SQL, as in C<< having({posts => {'>' => \'1'}}) >>, or cast it (L<DBIx::QuickORM::Manual::Dialects/"SQL YOU WRITE">).

=back

=head1 FIELD SPECS

    my $stat = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',                       # a plain field keeps its type and foreign key
            posts   => [count => '*'],                  # COUNT(*)
            titles  => sql('COUNT(DISTINCT title)'),    # any SQL, with no type or foreign key
            chars   => \'SUM(LENGTH(title))',           # short for sql(...)
            top     => [max => 'views'],                # min and max keep the field's type and key
            views   => [sum => 'views'],                # other functions keep neither

            # declare a foreign key on a computed field
            latest => {
                agg => [max => 'id'],
                fk  => 'posts',
            },
        })
        ->order_by('user_id')
        ->first;

    my $author = $stat->follow_fk('users')->only;    # through user_id
    my $latest = $stat->follow_fk('posts')->only;    # through latest

B<NOTES:>

=over 4

=item 1.

C<\'SQL'> is short for C<sql('SQL')> in C<fields()>, not in insert or update values. Those use C<sql()>, since C<\1> there is a JSON boolean.

=item 2.

C<group_by()> takes field names only.

=back

=head1 TYPES

    my $signups = $orm->handle('users')->fields({
        newest => [max => 'created'],
        total  => [count => '*'],
    })->only;

    my $year = $signups->field('newest')->datetime_ref->year;    # MAX kept created's type
    my $text = $signups->raw_field('newest');                    # the value as fetched

    my $span = $orm->handle('users')->fields({
        # like takes the type and keys of created
        first => {
            sql  => sql("date_trunc('day', MIN(created))"),
            like => 'created',
        },
        # or name the type yourself
        last => {
            sql     => sql("date_trunc('day', MAX(created))"),
            type    => 'DateTime',
            db_type => 'timestamptz',
        },
    })->only;

B<NOTES:>

=over 4

=item 1.

An C<sql()> field inflates only if you give it C<like> or C<type>.

=item 2.

C<date_trunc()> is a PostgreSQL function. Other databases have their own functions.

=back

=head1 LIKE_AGGREGATES

C<min()> and C<max()> return one of the values they were given, so their
result is still a value of the field. The ORM keeps the field's type and
foreign keys for them, and a C<created> timestamp comes back as a DateTime.
Other aggregate functions, such as C<count()> and C<sum()>, make a new value
that gets no type. C<like_aggregates> names more functions that return one
of their inputs, so the ORM treats them the way it treats C<min()> and
C<max()>.

    my $orm = DBIx::QuickORM->new(
        credentials     => \%credentials,
        like_aggregates => ['any_value'],    # PostgreSQL 16 and later
    );

    my @by_name = $orm->handle('users')
        ->group_by('name')
        ->fields({
            name   => 'name',
            joined => [any_value => 'created'],
        })
        ->order_by('name')
        ->all;

    my $year = $by_name[0]->field('joined')->datetime_ref->year;    # a DateTime, like created

B<NOTES:>

=over 4

=item 1.

Plain fields, C<min>, and C<max> keep the field's type and single-field foreign keys. C<like_aggregates> adds functions to that list.

=back

=head1 OVER A JOIN

    my @by_author = $orm->handle('posts')
        ->join('users')
        ->group_by('users.id', 'users.name')
        ->fields({
            name   => 'users.name',
            posts  => [count => '*'],
            newest => [max => 'users.created'],
        })
        ->order_by('name')
        ->all;

    my ($name, $posts) = $by_author[0]->fields(qw/name posts/);

B<NOTES:>

=over 4

=item 1.

If you group a join, it returns aggregate rows, not join rows.

=item 2.

Fields are named C<table.field>, as on any join (L<DBIx::QuickORM::Manual::Joins>). C<order_by()> may name a selected field.

=back

=head1 HASHREFS

    my @data = $orm->handle('posts')->group_by('user_id')->data_only->all;

B<NOTES:>

=over 4

=item 1.

If you set C<row_class> on the handle, your class replaces L<DBIx::QuickORM::AggregateRow> (L<DBIx::QuickORM::Manual::RowClasses>).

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
