package DBIx::QuickORM::SQLBuilder::SQLAbstract;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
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
writes C<having> and C<order_by> as L<SQL::Abstract> 2.x does.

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

C<having> uses the C<where> syntax. C<order_by> uses the order syntax of L<SQL::Abstract>, and also takes C<sql()> markers.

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

Returns the C<ORDER BY> clause for C<$order>, as L<SQL::Abstract> writes it. See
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

    # A subclass may have its own sqla() or convert_where(), so only this class skips them.
    my $plain = ref($self) eq __PACKAGE__ ? $self->_plain_order($dialect, $order) : undef;
    return $plain if defined $plain;

    # The other markers would be bound, and every row sorts the same by a bound value.
    my @parts = map  { ref($_) eq 'HASH' ? values(%$_) : $_ } ref($order) eq 'ARRAY' ? @$order : $order;
    my ($bad) = grep { is_marker($_) && $_->kind ne 'sql' } map { ref($_) eq 'ARRAY' ? @$_ : $_ } @parts;
    croak "order_by() takes field names and sql(), but was given " . $bad->kind . "()" if $bad;

    my ($sql, @binds) = $self->sqla($dialect)->where(undef, $self->convert_where($order));
    $sql =~ s/^ //;
    return ($sql, @binds);
}

# _plain_order() and _plain_where() write the most common orders and conditions, exactly as SQL::Abstract does, which
# takes about ten times as long. An order may hold field names, {-asc => $name}, and {-desc => $name}. Returns undef for
# any other order.
my %DIRECTION = (-asc => ' ASC', -desc => ' DESC');

sub _plain_order {
    my $self = shift;
    my ($dialect, $order) = @_;
    return undef unless $order;    # SQL::Abstract writes no order for '0'

    my @sql;
    for my $part (ref($order) eq 'ARRAY' ? @$order : $order) {
        my ($name, $dir) = ref($part) eq 'HASH' && keys(%$part) == 1 ? (values(%$part), $DIRECTION{(keys %$part)[0]}) : ($part, '');
        return undef unless defined($dir) && defined($name) && !ref($name) && $name =~ m/^\w+(?:\.\w+)?\z/;
        push @sql => $self->_name($dialect, $name) . $dir;
    }

    return @sql ? 'ORDER BY ' . join(', ' => @sql) : undef;
}

my %COMPARE = map { $_ => 1 } qw/= != <> < <= > >=/;

# A condition may map field names to a plain value, undef, one comparison with a plain value, or a list of plain values.
# It may also be such conditions joined by and(). WhereBuilder::SQLAbstract calls this. Returns the SQL and an arrayref
# of binds, or nothing for any other condition.
sub _plain_where {
    my $self = shift;
    my ($dialect, $where, $arrays_as) = @_;
    my ($sql, @binds) = $self->_plain_clause($dialect, $where, $self->_arrays_as($arrays_as) eq 'in') or return;
    return ("( $sql )", \@binds);
}

# The same without the outer parentheses, and with the binds as a list.
sub _plain_clause {
    my $self = shift;
    my ($dialect, $where, $in) = @_;
    return unless ref($where) eq 'HASH' && %$where;

    my (@sql, @binds);
    my $sides = keys(%$where) == 1 && ref($where->{-and}) eq 'ARRAY' ? $where->{-and} : [];
    for my $side (@$sides) {
        my ($sql, @more) = $self->_plain_clause($dialect, $side, $in) or return;
        push @sql   => $sql;
        push @binds => @more;
    }

    for my $key (@$sides ? () : sort keys %$where) {
        return unless $key =~ m/^\w+(?:\.\w+)?\z/;
        my ($name, $value) = ($self->_name($dialect, $key), $where->{$key});
        if (!defined $value) {
            push @sql => "$name IS NULL";
            next;
        }

        my $type = ref($value);
        my ($op, @values) = $type eq 'HASH' ? %$value : ('=', $type eq 'ARRAY' && $in ? @$value : $value);
        return if grep { !defined($_) || ref($_) } @values;
        return if $type eq 'ARRAY' && @values && $values[0] =~ m/^-(?:and|or)$/i;    # not a value for SQL::Abstract
        return unless ($type eq 'ARRAY' || @values == 1) && $COMPARE{$op};

        push @sql   => @values > 1 ? "$name IN ( " . join(', ' => ('?') x @values) . ' )' : @values ? "$name $op ?" : '0=1';
        push @binds => map { [$key => $_] } @values;
    }

    return (@sql == 1 ? $sql[0] : '( ' . join(' AND ' => @sql) . ' )', @binds);
}

=pod

=over 4

=item $sqla = $builder->sqla($dialect)

=item $sqla = $builder->sqla($dialect, arrays_as => 'or')

Returns the L<SQL::Abstract> object for the quote character of the dialect and
the C<arrays_as> setting.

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

=item 4.

A list that holds only the text C<-and> or C<-or>, as in C<< {name => ['-or']} >>, looks for that text. L<SQL::Abstract> alone would read it as an operator without values, and every row would match.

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

    if ($type eq 'ARRAY') {
        # SQL::Abstract reads -and or -or at the start of a list as an operator. A list of nothing else would be no
        # condition, and every row would match. The text can only be a value there, so it goes in twice: SQL::Abstract
        # takes the first as the operator, and under -in both are values.
        return [@$where, @$where] if @$where == 1 && ($where->[0] // '') =~ m/^-(?:and|or)$/i;
        return [map { $self->_convert_where($_, $ops) } @$where];
    }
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
        # The list under -value is one value, such as an array of PostgreSQL
        elsif ($key eq '-value' && ref($value) eq 'ARRAY') { $out{$key} = $value }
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
