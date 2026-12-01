package DBIx::QuickORM::Role::SQLBuilder;
use strict;
use warnings;

our $VERSION = '0.000033';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::SQLBuilder - The interface a handle builds SQL through.

=head1 DESCRIPTION

A L<DBIx::QuickORM::Handle> turns its request into SQL through the ORM's
C<sql_builder>. L<DBIx::QuickORM::SQLBuilder::SQLAbstract> is the default.
Any class composing this role can replace it. The ORM's CRUD operations write
their own SQL and do not use the builder.

Each method but C<combine_where> returns new SQL and a new arrayref of
binds, and executes nothing. C<combine_where> returns a condition. A bind is
C<[$field, $value]>: C<$field> names the field of the source's table the
value is compared with or written to, and decides how the value is bound. It
is undef when there is none.

A value may be a C<raw>, C<inflated>, or C<binary> marker
(L<DBIx::QuickORM::Value>), which the Connection resolves when it runs the
SQL. Identifiers are quoted through the dialect.

A C<where> and an order are opaque to everything but the builder, which
documents the syntax it accepts. Every builder must accept a hashref of field
names to plain values, meaning each field equals its value (undef: C<IS
NULL>), since the ORM builds that form itself. It must also accept value
markers as values in a C<where>.

A handle sends its C<where> with C<where_builders>: the where builders
(L<DBIx::QuickORM::Role::WhereBuilder>) to render it through, the first that
can build it winning. A builder should use them for the C<WHERE>. One that
ignores them renders every C<where> itself.

=head1 SYNOPSIS

A builder that tags the SQL of C<select>, handing everything to the default
builder:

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

    # runs: /* my-app */ SELECT ... FROM "users" WHERE ( "name" = ? )
    my @bobs = $orm->handle('users')
        ->where({name => 'Bob'})
        ->all;

=head1 REQUIRED METHODS

C<$source> is a L<DBIx::QuickORM::Role::Source> and C<$dialect> a
L<DBIx::QuickORM::Dialect> object. Without a C<where>, C<update> and C<delete>
write every row.

=over 4

=item ($sql, \@binds) = $builder->select($source, $dialect, fields => $fields, where => $where, where_builders => \@builders, group_by => \@fields, having => $having, order_by => $order, limit => $n, offset => $n)

A C<SELECT>. Each request key is optional. A field name anywhere may be
qualified as C<name.field>.

=over 4

=item *

C<fields>: an arrayref of field names, or a hashref of output names to what
each selects: a field name, an C<sql> marker, or C<[$FUNC, $field]> for
C<FUNC(field)> with the field quoted (the handle has checked C<$FUNC> is a
word). Without it every column is selected.

=item *

C<group_by>: field names.

=item *

C<having>: a condition in the C<where> syntax.

=item *

C<order_by>: may name output names.

=back

A handle sends what it has set. It adds C<where_builders> to every C<where>,
and sends C<fields> unless its source is a query with none set. A grouped
handle (C<group_by> or C<having>) sends computed C<fields>, by default its
C<group_by> fields:

    my $h = $orm->handle('users')
        ->fields(['name'])
        ->where({name => 'Bob'})
        ->order_by('name')
        ->limit(10);

    my @bobs = $h->all;

    # asks the SQL builder for
    my ($sql, $binds) = $orm->sql_builder->select(
        $h->source,
        $orm->connection->dialect,
        fields         => ['name', 'id'],    # the handle adds the primary key
        where          => {name => 'Bob'},
        where_builders => $orm->where_builders,
        order_by       => 'name',
        limit          => 10,
    );

=item ($sql, \@binds) = $builder->count($source, $dialect, where => $where, where_builders => \@builders)

C<SELECT COUNT(*)>, its one column named C<count>.

=item ($sql, \@binds) = $builder->update($source, $dialect, \%values, where => $where, where_builders => \@builders)

An C<UPDATE> setting each field to its value. An C<sql> marker as a value is
written into the SQL with its binds.

    use DBIx::QuickORM::Value qw/sql/;

    my $h = $orm->handle('posts')->where({id => 7});
    $h->update({views => sql('views + ?', 1)});

    # asks the SQL builder for
    my ($sql, $binds) = $orm->sql_builder->update(
        $h->source,
        $orm->connection->dialect,
        {views => sql('views + ?', 1)},    # sql and binary markers as given
        where          => {id => 7},
        where_builders => $orm->where_builders,
    );

Values arrive deflated: a C<raw> marker unwrapped as it is, an C<inflated>
marker or an inflated value deflated by its field's type.

=item ($sql, \@binds) = $builder->delete($source, $dialect, where => $where, where_builders => \@builders)

A C<DELETE> of the rows matching the C<where>.

=item $where = $builder->combine_where(op => $op, left => $left, right => $right)

One condition, in the builder's syntax, that holds when both sides hold
(C<op> C<'and'>) or when either does (C<'or'>).

    my $either = $orm->handle('users')
        ->where({name => 'Bob'})
        ->or({name => 'Ann'});

    # asks the SQL builder for
    my $where = $orm->sql_builder->combine_where(
        op    => 'or',
        left  => {name => 'Bob'},
        right => {name => 'Ann'},
    );
    # the default builder: {-or => [{name => 'Bob'}, {name => 'Ann'}]}
    # which becomes $either->where

This serves a handle's C<and> and C<or>: C<$left> is the handle's C<where>,
C<$right> the new condition. Value markers in either side must still work in
the result.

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
