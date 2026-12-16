package DBIx::QuickORM::SQLBuilder::SQLAbstract;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak/;
use Scalar::Util qw/blessed/;
use SQL::Abstract 2.000003;

use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::WhereBuilder::SQLAbstract();
use DBIx::QuickORM::Util qw/is_marker is_sql/;

use Object::HashBase qw{
    +sqla
    +field_lists
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::SQLBuilder';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SQLBuilder::SQLAbstract - The default SQL builder.

=head1 DESCRIPTION

This is the default SQL builder. Handles use it unless you pass another
builder to the ORM as C<sql_builder>. It renders the C<WHERE> through the
request's where builders, and C<having> and C<order_by> through
L<SQL::Abstract> 2.x.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        sql_builder => 'DBIx::QuickORM::SQLBuilder::SQLAbstract',    # the default
    );

    my $builder = $orm->sql_builder;
    my $users   = $orm->handle('users')->source;
    my $dialect = $orm->connection->dialect;

    my ($sql, $binds) = $builder->select(
        $users,
        $dialect,
        where => {name => 'bob'},
        limit => 10,
    );
    # $sql:   SELECT * FROM "users" WHERE ( "name" = ? ) LIMIT 10
    # $binds: [['name', 'bob']]

B<NOTES:>

=over 4

=item 1.

Each method croaks if the request has a key it does not know.

=item 2.

The default for C<where_builders> is L<DBIx::QuickORM::WhereBuilder::SQLAbstract> alone.

=item 3.

Croaks if no where builder takes the C<where>.

=item 4.

C<having> uses the C<where> syntax. C<order_by> uses the order syntax of L<SQL::Abstract>.

=item 5.

C<limit> and C<offset> must be non-negative integers. They are written into the SQL.

=back

For the C<where> forms see L<DBIx::QuickORM::WhereBuilder::SQLAbstract>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $builder = DBIx::QuickORM::SQLBuilder::SQLAbstract->new

Returns a new builder.

    my $builder = DBIx::QuickORM::SQLBuilder::SQLAbstract->new;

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

If C<having> names a computed field and the dialect cannot use the alias in C<HAVING>, the SQL of the computed field is written in its place.

=item 4.

C<$FUNC> in C<[$FUNC, $field]> is written into the SQL as given. Pass only fixed names, never user input.

=item 5.

If the source is a query and the request adds nothing to it, C<select()> returns the query as it is.

=back

=item ($sql, \@binds) = $builder->count($source, $dialect, where => $where, where_builders => \@builders)

Returns a C<SELECT COUNT(*) AS count> for the rows matched by the C<where>.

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
    # $sql:   SELECT COUNT(*) AS count FROM "users" WHERE ( "name" = ? )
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

# The largest signed 64-bit integer. PostgreSQL, SQLite, DuckDB, and the MySQL family all accept it as a LIMIT, so an
# offset without a limit can use it.
my $NO_LIMIT = '9223372036854775807';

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
    my ($sql, $binds) = $self->_from("SELECT $fields FROM", $source, $dialect, (map { ($_ => $request{$_}) } qw/where where_builders arrays_as group_by having order_by/), computed => $computed);
    unshift @$binds => @$field_binds;

    my ($limit, $offset) = map { $self->_count_arg($_, $request{$_}) } qw/limit offset/;
    $limit //= $NO_LIMIT if defined $offset;
    $sql .= " LIMIT $limit"   if defined $limit;
    $sql .= " OFFSET $offset" if defined $offset;

    return ($sql, $binds);
}

sub count {
    my $self = shift;
    my ($source, $dialect, %request) = @_;
    $self->_check(count => \%WHERE, \%request);
    return $self->_from('SELECT COUNT(*) AS count FROM', $source, $dialect, %request);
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

=over 4

=item $sqla = $builder->sqla($dialect)

=item $sqla = $builder->sqla($dialect, arrays_as => 'or')

Returns the L<SQL::Abstract> object for the quote character of the dialect and
the C<arrays_as> setting. It is made on first use.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=over 4

=item * arrays_as => $as - Optional: C<'in'> (the default) turns on L<SQL::Abstract>'s C<array_as_in>, and C<'or'> leaves it off. Croaks on any other value.

=back

    my ($sql, @binds) = $builder->sqla($dialect)->where({name => 'bob'});
    # $sql:   ' WHERE ( "name" = ? )'
    # @binds: (['name', 'bob'])

=back

=cut

sub sqla {
    my $self = shift;
    my ($dialect, %params) = @_;
    my $as = $params{arrays_as} // 'in';
    return $self->{+SQLA}->{$dialect->quote_char . "\0$as"} //= SQL::Abstract->new($self->_sqla_args($dialect, $as));
}

# Never pass injection_guard, so SQL::Abstract's default guard stays on. It refuses operator names holding ';' or
# starting with GO.
sub _sqla_args {
    my $self = shift;
    my ($dialect, $arrays_as) = @_;
    $arrays_as //= 'in';
    croak "'arrays_as' must be 'in' or 'or', got '$arrays_as'" unless $arrays_as eq 'in' || $arrays_as eq 'or';
    return (quote_char => $dialect->quote_char, name_sep => '.', bindtype => 'columns', array_as_in => $arrays_as eq 'in' ? 1 : 0);
}

=pod

=over 4

=item $where = $builder->convert_where($where)

Returns a copy of C<$where> with every value marker, at any depth, converted to
the form expected by L<SQL::Abstract>.

B<Arguments:>

=over 4

=item 1.

$where - Required: A C<where> in L<SQL::Abstract>'s syntax.

=back

    use DBIx::QuickORM::Value qw/sql inflated raw/;

    my $where = $builder->convert_where({
        name  => sql('= lower(?)', 'BOB'),
        email => inflated(undef),
        id    => raw(5),
    });
    # {
    #     name  => \['= lower(?)', [undef, 'BOB']],
    #     email => undef,
    #     id    => {-value => raw(5)},
    # }

B<NOTES:>

=over 4

=item 1.

If a value is a L<DBIx::QuickORM::Handle>, it becomes a subquery. Directly under a field it is written as C<IN (SELECT ...)>, and under C<-in> or C<-not_in> as that operator. Under any other operator it is in parentheses.

=item 2.

If a marker holds undef, it becomes a plain undef, which is written as C<IS NULL>.

=item 3.

If a field's value is C<\1> or C<\0>, it becomes 1 or 0, a boolean, where L<SQL::Abstract> would write it as SQL. Under an operator, for example C<< {n => {'>' => \'2'}} >>, it stays literal SQL.

=back

=back

=cut

sub convert_where {
    my $self = shift;
    my ($where) = @_;
    return $self->_convert_where($where, 0);
}

# $ops is true inside the value under a field (an operator hash or an array), at every depth.
sub _convert_where {
    my $self = shift;
    my ($where, $ops) = @_;
    my $type = ref($where) or return $where;

    if (blessed($where)) {
        return $self->_subquery($where, 1) if $where->isa('DBIx::QuickORM::Handle');
        return $where unless is_marker($where);
        # so SQL::Abstract writes IS NULL
        return undef              unless $where->kind eq 'sql' || defined $where->value;
        return {-value => $where} unless $where->kind eq 'sql';
        return \[$where->value, map { [undef, $_] } @{$where->binds}];
    }

    return [map { $self->_convert_where($_, $ops) } @$where] if $type eq 'ARRAY';
    return $where unless $type eq 'HASH';

    my %out;
    for my $key (keys %$where) {
        my $value = $where->{$key};
        if (blessed($value) && $value->isa('DBIx::QuickORM::Handle')) {
            # Directly under a field a subquery is an IN. SQL::Abstract writes the parentheses an IN needs.
            my $in  = !$ops && $key !~ m/^-/;
            my $sub = $self->_subquery($value, !$in && $key !~ m/^-?(?:not[_ ])?in\z/i);
            $out{$key} = $in ? {-in => $sub} : $sub;
        }
        elsif ($ops || $key =~ m/^-/) {
            $out{$key} = $self->_convert_where($value, $ops);
        }
        # {field => \1} is a boolean. SQL::Abstract would write the invalid SQL "field 1".
        elsif (ref($value) eq 'SCALAR' && defined($$value) && $$value =~ m/^[01]\z/) {
            $out{$key} = $$value;
        }
        else {
            $out{$key} = $self->_convert_where($value, 1);
        }
    }
    return \%out;
}

sub _subquery {
    my $self = shift;
    my ($handle, $parens) = @_;
    my ($sql,    $binds)  = $handle->_subquery;
    return \[($parens ? "($sql)" : $sql), @$binds];
}

sub _check {
    my $self = shift;
    my ($method, $known, $request) = @_;
    my @unknown = sort grep { !$known->{$_} } keys %$request;
    croak "Unknown request key(s) for $method(): " . join(', ' => @unknown) if @unknown;
}

sub _from {
    my $self = shift;
    my ($prefix, $source, $dialect, %clauses) = @_;

    my $sqla = $self->sqla($dialect, arrays_as => $clauses{arrays_as});
    my ($from, $from_binds)   = $source->from_sql($dialect);
    my ($where, $where_binds) = $self->_where_clause($source, $dialect, @clauses{qw/where where_builders arrays_as/});
    my $sql = "$prefix $from$where";

    $sql .= ' GROUP BY ' . join(', ' => map { $self->_name($dialect, $_) } @{$clauses{group_by}}) if $clauses{group_by};

    # SQL::Abstract writes nothing when there is no having or order, so it is only called when one is given.
    my ($having, @having_binds) = ('');
    if (defined $clauses{having}) {
        my $having_sqla = $clauses{computed} ? $self->_computed_sqla($dialect, $clauses{computed}, $clauses{arrays_as}) : $sqla;
        ($having, @having_binds) = $having_sqla->where($self->convert_where($clauses{having}));
        $having =~ s/^ WHERE / HAVING /;
    }
    my ($order, @order_binds) = defined($clauses{order_by}) ? $sqla->where(undef, $clauses{order_by}) : ('');

    return ("$sql$having$order", [@$from_binds, @$where_binds, @having_binds, @order_binds]);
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

sub _computed_sqla {
    my $self = shift;
    my ($dialect, $computed, $arrays_as) = @_;

    my $sqla = SQL::Abstract->new($self->_sqla_args($dialect, $arrays_as));
    $sqla->wrap_expander(
        ident => sub {
            my ($orig) = @_;
            return sub {
                my ($sqla, $type, $ident) = @_;
                my $name = ref($ident) ? join('.' => @$ident) : $ident;
                if (my $expr = $computed->{$name}) {
                    return {-literal => [@$expr]};    # the SQL, then its binds, already [undef, $value] pairs
                }
                return $orig ? $sqla->$orig($type, $ident) : {-ident => ref($ident) ? $ident : [split m/\./, $ident, -1]};
            };
        },
    );

    return $sqla;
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
    croak "'$name' must be a non-negative integer, got '$value'" unless $value =~ m/^\d+\z/;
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
