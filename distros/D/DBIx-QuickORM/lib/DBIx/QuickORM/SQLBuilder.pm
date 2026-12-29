package DBIx::QuickORM::SQLBuilder;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak/;

use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::WhereBuilder::SQLAbstract();
use DBIx::QuickORM::Util qw/is_sql/;

use Object::HashBase qw{
    +field_lists
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::SQLBuilder';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SQLBuilder - A base class for SQL builders.

=head1 DESCRIPTION

Subclass this to write an SQL builder that chooses its own syntax for
C<having> and C<order_by>. The base class writes the rest of each statement:
the fields, C<FROM>, C<WHERE> through the request's where builders,
C<GROUP BY>, the limit and offset, and the values an C<UPDATE> sets. A
subclass writes C<HAVING> and C<ORDER BY> with the methods under
L</SUBCLASSING>. The default builder,
L<DBIx::QuickORM::SQLBuilder::SQLAbstract>, is a subclass.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

This builder takes C<having> as literal SQL, and C<order_by> as a field name
or an arrayref of them:

=for highlighter language=perl

    package My::SQLBuilder;
    use parent 'DBIx::QuickORM::SQLBuilder';

    sub having_sql {
        my ($self, $dialect, $having, %opts) = @_;
        return ("HAVING ($having)");
    }

    sub order_by_sql {
        my ($self, $dialect, $order) = @_;
        my @fields = ref($order) ? @$order : ($order);
        return ('') unless @fields;
        return ('ORDER BY ' . join(', ' => map { $dialect->quote_identifier($_) } @fields));
    }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        sql_builder => 'My::SQLBuilder',
    );

    # SELECT ... FROM "users" WHERE ( "name" = ? ) ORDER BY "name"
    my @bobs = $orm->handle('users')->where({name => 'Bob'})->order_by(['name'])->all;

B<NOTES:>

=over 4

=item 1.

Each method croaks if the request has a key it does not know.

=item 2.

The default for C<where_builders> is L<DBIx::QuickORM::WhereBuilder::SQLAbstract> alone.

=item 3.

Croaks if no where builder takes the C<where>.

=item 4.

C<limit> and C<offset> must be non-negative integers. They are written into the SQL.

=item 5.

C<select()> croaks if the request has C<having> or C<order_by> and no subclass writes the matching method from L</SUBCLASSING>.

=back

=head1 ATTRIBUTES AND METHODS

The examples use the default builder:

    my $builder = $orm->sql_builder;    # DBIx::QuickORM::SQLBuilder::SQLAbstract
    my $users   = $orm->handle('users')->source;
    my $dialect = $orm->connection->dialect;

=over 4

=item ($sql, \@binds) = $builder->select($source, $dialect, where => $where)

=item ($sql, \@binds) = $builder->select($source, $dialect, %request)

Returns a C<SELECT> of the request's fields, conditions, order, limit, and offset.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=item 3.

%request - Optional: The keys L<DBIx::QuickORM::Role::SQLBuilder> lists for C<select()>.

=back

    my $posts = $orm->handle('posts')->source;

    my ($sql, $binds) = $builder->select(
        $posts,
        $dialect,
        fields => {
            user_id => 'user_id',
            posts   => ['count', 'id'],
        },
        group_by => ['user_id'],
        having   => {posts => {'>' => 1}},
        order_by => {-desc => 'posts'},
        offset   => 5,
    );
    # $sql: SELECT count("id") AS "posts", "user_id" AS "user_id" FROM "posts"
    #       GROUP BY "user_id" HAVING ( count("id") > ? ) ORDER BY "posts" DESC
    #       LIMIT 9223372036854775807 OFFSET 5
    # $binds: [['posts', 1]]

B<NOTES:>

=over 4

=item 1.

If C<offset> is given without C<limit>, the limit is the largest 64-bit integer, since some databases take an C<OFFSET> only after a C<LIMIT>.

=item 2.

Computed fields appear in the SQL in name order.

=item 3.

If the dialect cannot use an alias in C<HAVING>, C<having_sql()> gets the SQL of each computed field, and the default builder writes it in place of the field's name.

=item 4.

C<$FUNC> in C<[$FUNC, $field]> is written into the SQL as given. Pass only fixed names, never user input.

=item 5.

If the source is a query and the request adds nothing to it, C<select()> returns the query as it is.

=back

=item ($sql, \@binds) = $builder->count($source, $dialect, where => $where, where_builders => \@builders)

Returns a C<SELECT COUNT(*) AS "count"> for the rows matched by the C<where>.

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

=item * arrays_as => $as - Optional: C<'in'> (the default) or C<'or'>, how an arrayref of values under a field is written.

=back

    my ($sql, $binds) = $builder->count($users, $dialect, where => {name => 'bob'});
    # $sql:   SELECT COUNT(*) AS "count" FROM "users" WHERE ( "name" = ? )
    # $binds: [['name', 'bob']]

=item ($sql, \@binds) = $builder->update($source, $dialect, \%values, where => $where, where_builders => \@builders)

Returns an C<UPDATE> that sets each field to its value. The fields appear in name order.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 2.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=item 3.

\%values - Required: A hashref of fields to their new values. It must hold at least one field.

=back

=over 4

=item * where => $where - Optional: The condition.

=item * where_builders => \@builders - Optional: The where builders to render C<where> through.

=item * arrays_as => $as - Optional: C<'in'> (the default) or C<'or'>, how an arrayref of values under a field is written.

=back

    use DBIx::QuickORM::Value qw/sql/;

    my ($sql, $binds) = $builder->update(
        $orm->handle('posts')->source,
        $dialect,
        {views => sql('views + ?', 1)},
        where => {id => 7},
    );
    # $sql:   UPDATE "posts" SET "views" = views + ? WHERE ( "id" = ? )
    # $binds: [[undef, 1], ['id', 7]]

B<NOTES:>

=over 4

=item 1.

If a value is an C<sql()> marker, its SQL is written into the statement and its binds are tied to no field.

=item 2.

If a value is a C<binary()> marker, it is bound as binary whatever the field type.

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

=item * arrays_as => $as - Optional: C<'in'> (the default) or C<'or'>, how an arrayref of values under a field is written.

=back

    my ($sql, $binds) = $builder->delete($users, $dialect, where => {name => 'bob'});
    # $sql:   DELETE FROM "users" WHERE ( "name" = ? )
    # $binds: [['name', 'bob']]

=item $where = $builder->combine_where(op => $op, left => $left, right => $right)

Returns C<< {-and => [$left, $right]} >> when C<op> is C<'and'>, and C<< {-or => [$left, $right]} >> when it is C<'or'>.

B<Arguments:>

=over 4

=item * op => $op - Required: C<'and'> or C<'or'>.

=item * left => $left - Required: A condition.

=item * right => $right - Required: A condition.

=back

    my $both = $builder->combine_where(
        op    => 'and',
        left  => {name => 'Bob'},
        right => 'id > 10 OR id < 5',
    );
    # {-and => [{name => 'Bob'}, \['( id > 10 OR id < 5 )']]}

If one side matches every row, the builder does not combine the two:

    my $any = $builder->combine_where(
        op    => 'or',
        left  => {name => 'Bob'},
        right => {},
    );
    # {}

B<NOTES:>

=over 4

=item 1.

If a side is wholly literal SQL (a string, an C<sql()> marker, or C<< \[...] >>), it is wrapped in parentheses.

=item 2.

Undef, an empty string, and an empty hash or array match every row. If one side is such a value, C<and> returns the other side and C<or> returns C<{}>.

=back

=back

=cut

my %SELECT  = map { $_ => 1 } qw/fields where where_builders arrays_as order_by limit offset group_by having/;
my %WHERE   = map { $_ => 1 } qw/where where_builders arrays_as/;
my %COMBINE = map { $_ => 1 } qw/op left right/;

sub select {
    my $self = shift;
    my ($source, $dialect, %request) = @_;
    $self->_check(select => \%SELECT, \%request);

    my @given = grep { defined $request{$_} } keys %request;
    if (!@given and my @query = $source->query_sql) {
        return @query;
    }

    my ($fields, $field_binds) = $self->_fields($dialect, $request{fields});
    my $computed = $self->_having_computed($dialect, @request{qw/fields having/});
    my ($sql, $binds) = $self->_from("SELECT $fields FROM", $source, $dialect, (map { ($_ => $request{$_}) } qw/where where_builders arrays_as group_by having order_by/), computed => $computed, ordered => \my $ordered);
    unshift @$binds => @$field_binds;

    my ($limit, $offset) = map { $self->_count_arg($_, $request{$_}) } qw/limit offset/;
    $sql .= ' ' . $dialect->limit_sql($limit, $offset, $ordered) if defined($limit) || defined($offset);

    return ($sql, $binds);
}

sub count {
    my $self = shift;
    my ($source, $dialect, %request) = @_;
    $self->_check(count => \%WHERE, \%request);
    return $self->_from('SELECT COUNT(*) AS ' . $dialect->quote_identifier('count') . ' FROM', $source, $dialect, %request);
}

sub update {
    my $self = shift;
    my ($source, $dialect, $values, %request) = @_;
    $self->_check(update => \%WHERE, \%request);
    croak "update() needs a hashref of at least one value" unless ref($values) eq 'HASH' && %$values;

    my (@set, @binds);
    for my $field (sort keys %$values) {
        my ($sql, @value_binds) = $self->_value($field, $values->{$field});
        push @set   => $dialect->quote_identifier($field) . " = $sql";
        push @binds => @value_binds;
    }

    my ($from,  $from_binds)  = $source->from_sql($dialect);
    my ($where, $where_binds) = $self->_where_clause($source, $dialect, @request{qw/where where_builders arrays_as/});
    return ("UPDATE $from SET " . join(', ' => @set) . $where, [@$from_binds, @binds, @$where_binds]);
}

sub delete {
    my $self = shift;
    my ($source, $dialect, %request) = @_;
    $self->_check(delete => \%WHERE, \%request);
    return $self->_from('DELETE FROM', $source, $dialect, %request);
}

sub combine_where {
    my $self   = shift;
    my %params = @_;
    $self->_check(combine_where => \%COMBINE, \%params);

    my ($op, $left, $right) = @params{qw/op left right/};
    croak "combine_where() takes op 'and' or 'or'" unless defined($op) && $op =~ m/^(?:and|or)\z/;

    my $empty = sub { my $r = ref($_[0]); !defined($_[0]) || ($r eq 'HASH' && !%{$_[0]}) || ($r eq 'ARRAY' && !@{$_[0]}) || ($r eq '' && $_[0] eq '') };
    return {}     if $op eq 'or' && ($empty->($left) || $empty->($right));
    return $right if $empty->($left);
    return $left  if $empty->($right);
    return {"-$op" => [map { $self->_group($_) } $left, $right]};
}

=pod

=head1 SUBCLASSING

A subclass must write these methods. C<select()> calls each one only when the
request has its key. The versions in this class croak.

Each returns the clause, starting with its keyword, then its binds. A bind is
C<[$field, $value]>. To add no clause, return an empty string.

=over 4

=item ($sql, @binds) = $builder->having_sql($dialect, $having, computed => \%computed, arrays_as => $as)

Returns the C<HAVING> clause for the request's C<having>.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=item 2.

$having - Required: The request's C<having>.

=back

=over 4

=item * computed => \%computed - A hashref of computed field names to C<[$sql, @binds]> when the dialect cannot use an alias in C<HAVING>, and undef when it can or the request has no computed fields. Write a computed field's SQL wherever C<$having> names that field. Each of those binds is C<[undef, $value]>.

=item * arrays_as => $as - The request's C<arrays_as>: C<'in'> (the default) or C<'or'>.

=back

=item ($sql, @binds) = $builder->order_by_sql($dialect, $order)

Returns the C<ORDER BY> clause for the request's C<order_by>. When it returns
an empty string, C<limit_sql()> on the dialect is told the query has no order.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=item 2.

$order - Required: The request's C<order_by>.

=back

=back

=cut

sub having_sql {
    my $self = shift;
    croak((ref($self) || $self) . " must implement having_sql() to subclass DBIx::QuickORM::SQLBuilder");
}

sub order_by_sql {
    my $self = shift;
    croak((ref($self) || $self) . " must implement order_by_sql() to subclass DBIx::QuickORM::SQLBuilder");
}

sub _check {
    my $self = shift;
    my ($method, $known, $request) = @_;
    my @unknown = sort grep { !$known->{$_} } keys %$request;
    croak "Unknown request key(s) for $method(): " . join(', ' => @unknown) if @unknown;
}

sub _arrays_as {
    my $self = shift;
    my ($as) = @_;
    $as //= 'in';
    croak "'arrays_as' must be 'in' or 'or', got '$as'" unless $as eq 'in' || $as eq 'or';
    return $as;
}

sub _from {
    my $self = shift;
    my ($prefix, $source, $dialect, %clauses) = @_;

    my $arrays_as = $self->_arrays_as($clauses{arrays_as});
    my ($from, $from_binds)   = $source->from_sql($dialect);
    my ($where, $where_binds) = $self->_where_clause($source, $dialect, @clauses{qw/where where_builders/}, $arrays_as);
    my $sql = "$prefix $from$where";

    $sql .= ' GROUP BY ' . join(', ' => map { $self->_name($dialect, $_) } @{$clauses{group_by}}) if $clauses{group_by};

    my ($having, @having_binds) = defined($clauses{having})   ? $self->having_sql($dialect, $clauses{having}, computed => $clauses{computed}, arrays_as => $arrays_as) : ('');
    my ($order,  @order_binds)  = defined($clauses{order_by}) ? $self->order_by_sql($dialect, $clauses{order_by})                                                      : ('');
    ${$clauses{ordered}} = length($order) ? 1 : 0 if $clauses{ordered};

    $sql .= " $having" if length $having;
    $sql .= " $order"  if length $order;

    return ($sql, [@$from_binds, @$where_binds, @having_binds, @order_binds]);
}

my @DEFAULT_CHAIN = ('DBIx::QuickORM::WhereBuilder::SQLAbstract');

sub _where_clause {
    my $self = shift;
    my ($source, $dialect, $where, $chain, $arrays_as) = @_;
    return ('', []) unless defined($where) && (ref($where) || length($where));

    for my $builder (@{$chain // \@DEFAULT_CHAIN}) {
        next unless $builder->can_build_where($where);
        my ($sql, $binds) = $builder->build_where($where, $source, $dialect, arrays_as => $arrays_as // 'in');
        return (length($sql) ? " WHERE $sql" : '', $binds);
    }

    croak "No where builder can build this where: " . (ref($where) || $where);
}

sub _fields {
    my $self = shift;
    my ($dialect, $fields) = @_;

    return ('*', []) unless $fields;

    # Handles send the same few field lists again and again, so each list is quoted once per dialect and quote
    # character. The cache grows with each distinct list and has no cap.
    if (ref($fields) eq 'ARRAY') {
        my $key = join "\0" => (ref($dialect) || $dialect), $dialect->quote_char, @$fields;
        return ($self->{+FIELD_LISTS}->{$key} //= join(', ' => map { $self->_name($dialect, $_) } @$fields), []);
    }

    my (@sql, @binds);
    for my $name (sort keys %$fields) {
        my ($sql, @expr_binds) = $self->_expr($dialect, $fields->{$name});
        push @sql   => "$sql AS " . $dialect->quote_identifier($name);
        push @binds => @expr_binds;
    }

    return (join(', ' => @sql), \@binds);
}

sub _expr {
    my $self = shift;
    my ($dialect, $expr) = @_;
    return $self->_value(undef, $expr)                                                            if is_sql($expr);
    return ("$expr->[0](" . ($expr->[1] eq '*' ? '*' : $self->_name($dialect, $expr->[1])) . ')') if ref($expr) eq 'ARRAY';
    return ($self->_name($dialect, $expr));
}

sub _having_computed {
    my $self = shift;
    my ($dialect, $fields, $having) = @_;
    return undef unless defined($having) && ref($fields) eq 'HASH' && %$fields;
    return undef if $dialect->having_uses_alias;
    my %computed;
    for my $name (keys %$fields) {
        my ($sql, @binds) = $self->_expr($dialect, $fields->{$name});
        $sql = "($sql)" if is_sql($fields->{$name});                # sql() may hold a low-precedence operator
        $computed{$name} = [$sql, @binds];
    }
    return \%computed;
}

sub _name {
    my $self = shift;
    my ($dialect, $name) = @_;
    return join '.' => map { $dialect->quote_identifier($_) } split m/\./, $name, -1;
}

sub _count_arg {
    my $self = shift;
    my ($name, $value) = @_;
    return undef                                                 unless defined $value;
    croak "'$name' must be a non-negative integer, got '$value'" unless $value =~ m/^[0-9]+\z/;
    return $value;
}

sub _value {
    my $self = shift;
    my ($field, $value) = @_;
    return ('?',           [$field => $value]) unless is_sql($value);
    return ($value->value, map { [undef, $_] } @{$value->binds});
}

sub _group {
    my $self = shift;
    my ($side) = @_;
    return \["( $side )"] unless ref($side);
    return sql("( " . $side->value . " )", @{$side->binds}) if is_sql($side);
    return $side unless ref($side) eq 'REF' && ref($$side) eq 'ARRAY';
    my ($sql, @binds) = @$$side;
    return \["( $sql )", @binds];
}

no Importer;    # imported functions are not methods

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
