package DBIx::QuickORM::SQLBuilder::SQLAbstract;
use strict;
use warnings;

our $VERSION = '0.000041';

use Scalar::Util qw/blessed/;
use SQL::Abstract 2.000003;

use DBIx::QuickORM::Util qw/is_marker/;

use parent 'DBIx::QuickORM::SQLBuilder';
use Object::HashBase qw{
    +sqla
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SQLBuilder::SQLAbstract - The default SQL builder.

=head1 DESCRIPTION

This is the default SQL builder. Handles use it unless you pass another
builder to the ORM as C<sql_builder>. It subclasses
L<DBIx::QuickORM::SQLBuilder>, which writes most of each statement and
renders the C<WHERE> through the request's where builders. This class
renders C<having> and C<order_by> through L<SQL::Abstract> 2.x.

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

C<having> uses the C<where> syntax. C<order_by> uses the order syntax of L<SQL::Abstract>.

=back

For C<select()>, C<count()>, C<update()>, C<delete()>, and C<combine_where()>
see L<DBIx::QuickORM::SQLBuilder>. For the C<where> forms see
L<DBIx::QuickORM::WhereBuilder::SQLAbstract>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $builder = DBIx::QuickORM::SQLBuilder::SQLAbstract->new

Returns a new builder.

    my $builder = DBIx::QuickORM::SQLBuilder::SQLAbstract->new;

=item ($sql, @binds) = $builder->having_sql($dialect, $having, computed => \%computed, arrays_as => $as)

Returns the C<HAVING> clause for C<$having>, which uses the C<where> syntax of
L<SQL::Abstract>. See L<DBIx::QuickORM::SQLBuilder/SUBCLASSING>.

=item ($sql, @binds) = $builder->order_by_sql($dialect, $order)

Returns the C<ORDER BY> clause for C<$order>, written by L<SQL::Abstract>. See
L<DBIx::QuickORM::SQLBuilder/SUBCLASSING>.

=back

=cut

sub having_sql {
    my $self = shift;
    my ($dialect, $having, %opts) = @_;

    my $sqla = $opts{computed} ? $self->_computed_sqla($dialect, $opts{computed}, $opts{arrays_as}) : $self->sqla($dialect, arrays_as => $opts{arrays_as});
    my ($sql, @binds) = $sqla->where($self->convert_where($having));
    $sql =~ s/^ WHERE /HAVING /;
    return ($sql, @binds);
}

sub order_by_sql {
    my $self = shift;
    my ($dialect, $order) = @_;
    my ($sql,     @binds) = $self->sqla($dialect)->where(undef, $order);
    $sql =~ s/^ //;
    return ($sql, @binds);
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
    $arrays_as = $self->_arrays_as($arrays_as);
    return (quote_char => $dialect->quote_char, name_sep => '.', bindtype => 'columns', array_as_in => $arrays_as eq 'in' ? 1 : 0);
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
