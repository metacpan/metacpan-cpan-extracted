package DBIx::QuickORM::Role::SQLBuilder;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::SQLBuilder - The role composed by SQL builders.

=head1 DESCRIPTION

An SQL builder turns a handle's request into the SQL of a C<SELECT>,
C<COUNT>, C<UPDATE>, or C<DELETE>. L<DBIx::QuickORM::SQLBuilder::SQLAbstract>
is the default SQL builder. To replace it, pass another class or object that
composes this role as C<sql_builder> to C<new()> on the ORM. To write only
C<HAVING> and C<ORDER BY>, subclass L<DBIx::QuickORM::SQLBuilder> instead of
composing this role.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

This builder tags each C<SELECT> and passes everything else on to the default
builder:

=for highlighter language=perl

    package My::SQLBuilder;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::SQLBuilder';

    use DBIx::QuickORM::SQLBuilder::SQLAbstract;

    # the ORM calls new() without arguments on a class it is given
    sub new { bless {inner => DBIx::QuickORM::SQLBuilder::SQLAbstract->new}, shift }

    sub select {
        my ($self, $source, $dialect, %request) = @_;
        my ($sql, $binds) = $self->{inner}->select($source, $dialect, %request);
        return ("/* my-app */ $sql", $binds);
    }

    sub count         { my $self = shift; $self->{inner}->count(@_) }
    sub update        { my $self = shift; $self->{inner}->update(@_) }
    sub delete        { my $self = shift; $self->{inner}->delete(@_) }
    sub combine_where { my $self = shift; $self->{inner}->combine_where(@_) }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        sql_builder => 'My::SQLBuilder',    # a class name or an object
    );

    # /* my-app */ SELECT ... FROM "users" WHERE ( "name" = ? )
    my @bobs = $orm->handle('users')->where({name => 'Bob'})->all;

B<NOTES:>

=over 4

=item 1.

Each method returns SQL and binds, and runs nothing.

=item 2.

A bind is C<[$field, $value]>. The value is bound with the type of that field. If the field is undef, the value is bound without a type.

=item 3.

Every builder must accept a C<where> that maps fields to plain values, where undef means C<IS NULL>. The ORM builds that form itself.

=item 4.

Value markers (L<DBIx::QuickORM::Value>) must work as values in a C<where>.

=item 5.

A builder should render the C<WHERE> through the request's C<where_builders> (L<DBIx::QuickORM::Role::WhereBuilder>). If a builder ignores them, it has to render every form of C<where> itself.

=item 6.

The ORM writes the SQL for some operations itself and does not call the builder. Examples are C<insert()>, C<insert_many()>, and C<find()> on the ORM, and C<update()>, C<delete()>, and C<refresh()> on a row.

=item 7.

Without a C<where>, C<update()> and C<delete()> touch every row.

=back

=head1 ATTRIBUTES AND METHODS

=head2 REQUIRED METHODS

=over 4

=item ($sql, \@binds) = $builder->select($source, $dialect, where => $where)

=item ($sql, \@binds) = $builder->select($source, $dialect, %request)

Returns a C<SELECT>.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=over 4

=item * fields => \@names - Optional: Field names, or a hashref of output names to a field name, an C<sql()> marker, or C<[$FUNC, $field]>. The default is every field of the source.

=item * where => $where - Optional: The condition.

=item * where_builders => \@builders - Optional: The where builders to render C<where> through.

=item * arrays_as => $as - Optional: Controls how an arrayref of values for one field is written, C<'in'> or C<'or'>. The builder passes it on to the where builders, and uses it for C<having>.

=item * group_by => \@fields - Optional: Field names.

=item * having => $having - Optional: A condition in the C<where> syntax.

=item * order_by => $order - Optional: The order. It may refer to the output names given in C<fields>.

=item * limit => $n - Optional: A non-negative integer.

=item * offset => $n - Optional: A non-negative integer.

=back

A handle calls C<select()> like this:

    my $h = $orm->handle('users')
        ->fields(['name'])
        ->where({name => 'Bob'})
        ->order_by('name')
        ->limit(10);

    my @bobs = $h->all;

    # The handle makes this call to the SQL builder:
    my ($sql, $binds) = $orm->sql_builder->select(
        $h->source,
        $orm->connection->dialect,
        fields         => ['name', 'id'],    # the handle adds the primary key
        where          => {name => 'Bob'},
        where_builders => $orm->where_builders,
        arrays_as      => $orm->arrays_as,
        order_by       => 'name',
        limit          => 10,
    );

B<NOTES:>

=over 4

=item 1.

Any field name in the request may be qualified, as C<name.field>.

=item 2.

The builder may write C<$FUNC> of C<[$FUNC, $field]> into the SQL as given, because the handle has already checked that it is a word.

=back

=item ($sql, \@binds) = $builder->count($source, $dialect, where => $where, where_builders => \@builders)

Returns a C<SELECT COUNT(*)> whose one field is named C<count>.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=over 4

=item * where => $where - Optional: The condition.

=item * where_builders => \@builders - Optional: The where builders to render C<where> through.

=item * arrays_as => $as - Optional: Controls how an arrayref of values for one field is written, C<'in'> or C<'or'>. The builder passes it on to the where builders.

=back

    my $n = $orm->handle('users')->where({name => 'Bob'})->count;

    # The handle makes this call to the SQL builder:
    my ($sql, $binds) = $orm->sql_builder->count(
        $orm->handle('users')->source,
        $orm->connection->dialect,
        where          => {name => 'Bob'},
        where_builders => $orm->where_builders,
        arrays_as      => $orm->arrays_as,
    );

=item ($sql, \@binds) = $builder->update($source, $dialect, \%values, where => $where, where_builders => \@builders)

Returns an C<UPDATE> that sets each field to its value.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=item 3.

\%values - Required: A hashref of fields to their new values.

=back

=over 4

=item * where => $where - Optional: The condition.

=item * where_builders => \@builders - Optional: The where builders to render C<where> through.

=item * arrays_as => $as - Optional: Controls how an arrayref of values for one field is written, C<'in'> or C<'or'>. The builder passes it on to the where builders.

=back

    use DBIx::QuickORM::Value qw/sql/;

    my $h = $orm->handle('posts')->where({id => 7});
    $h->update({views => sql('views + ?', 1)});

    # The handle makes this call to the SQL builder:
    my ($sql, $binds) = $orm->sql_builder->update(
        $h->source,
        $orm->connection->dialect,
        {views => sql('views + ?', 1)},
        where          => {id => 7},
        where_builders => $orm->where_builders,
        arrays_as      => $orm->arrays_as,
    );

B<NOTES:>

=over 4

=item 1.

If a value is an C<sql()> marker, it is written into the SQL with its binds.

=item 2.

Other values arrive deflated by their field's type.

=back

=item ($sql, \@binds) = $builder->delete($source, $dialect, where => $where, where_builders => \@builders)

Returns a C<DELETE> for the rows matched by the C<where>.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=over 4

=item * where => $where - Optional: The condition.

=item * where_builders => \@builders - Optional: The where builders to render C<where> through.

=item * arrays_as => $as - Optional: Controls how an arrayref of values for one field is written, C<'in'> or C<'or'>. The builder passes it on to the where builders.

=back

    $orm->handle('posts')->where({views => 0})->delete;

    # The handle makes this call to the SQL builder:
    my ($sql, $binds) = $orm->sql_builder->delete(
        $orm->handle('posts')->source,
        $orm->connection->dialect,
        where          => {views => 0},
        where_builders => $orm->where_builders,
        arrays_as      => $orm->arrays_as,
    );

=item $where = $builder->combine_where(op => $op, left => $left, right => $right)

Returns one condition, in the builder's syntax, that holds when both sides
hold (C<and>) or when either side holds (C<or>). A handle calls it for
C<and()> and C<or()>.

B<Arguments:>

=over 4

=item * op => $op - Required: C<'and'> or C<'or'>.

=item * left => $left - Required: The handle's C<where>.

=item * right => $right - Required: The new condition.

=back

    my $either = $orm->handle('users')
        ->where({name => 'Bob'})
        ->or({name => 'Ann'});

    # The handle makes this call to the SQL builder:
    my $where = $orm->sql_builder->combine_where(
        op    => 'or',
        left  => {name => 'Bob'},
        right => {name => 'Ann'},
    );
    # the default builder: {-or => [{name => 'Bob'}, {name => 'Ann'}]}

B<NOTES:>

=over 4

=item 1.

Value markers in either side must still work in the result.

=back

=back

=cut

requires qw/select count update delete combine_where/;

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
