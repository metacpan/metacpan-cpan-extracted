package DBIx::QuickORM::WhereBuilder::SQLAbstract;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::WhereBuilder';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::WhereBuilder::SQLAbstract - Where builder for SQL::Abstract syntax.

=head1 DESCRIPTION

This where builder accepts L<SQL::Abstract> syntax. Value markers
(L<DBIx::QuickORM::Value>) are allowed anywhere in it. It accepts any
condition, so it is the last builder in the ORM's default C<where_builders> list.

B<WARNING:> Hash keys are written into the SQL as field names and operators.
Never pass it a hash built from untrusted input, such as decoded JSON or
request parameters. L<SQL::Abstract>'s C<injection_guard> refuses only operator
names that hold C<;> or start with C<GO>, and QuickORM keeps that guard on.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DBIx::QuickORM::Value qw/sql/;

    my $users = $orm->handle('users');

    my $like    = $users->where({name => {-like => 'B%'}});              # ( "name" LIKE ? )
    my $range   = $users->where({id => {'>' => 10, '<' => 20}});         # ( ( "id" < ? AND "id" > ? ) )
    my $in      = $users->where({id => {-in => [1, 2, 3]}});             # ( "id" IN ( ?, ?, ? ) )
    my $ids     = $users->where({id => [1, 2, 3]});                      # ( "id" IN ( ?, ?, ? ) )
    my $any     = $users->where([{name => 'Bob'}, {email => undef}]);    # ( ( "name" = ? OR "email" IS NULL ) )
    my $marker  = $users->where({id => {'>' => sql('? * 2', 5)}});       # ( "id" > ? * 2 )
    my $literal = $users->where({id => \['> ?', [id => 10]]});           # ( "id" > ? )

    # ( ( ( "id" = ? OR "id" > ? ) AND "name" = ? ) )
    my $mixed = $users->where({
        name => 'Bob',
        -or  => [
            {id => 2},
            {id => {'>' => 10}},
        ],
    });

To render every condition through this builder, make it the only entry in
C<where_builders>:

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract'],
    );

B<NOTES:>

=over 4

=item 1.

An arrayref joins its conditions with C<OR>. A hashref joins them with C<AND>.

=item 2.

Binds inside L<SQL::Abstract> literal SQL are C<[$field, $value]> pairs.

=item 3.

If you give an C<sql()> marker as the value of a field, start its SQL with the operator, such as C<< {id => sql('> ?', 10)} >>.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $wb->can_build_where($where)

Always returns true.

B<Arguments:>

=over 4

=item 1.

$where - Required: The condition given to C<where()> on the handle.

=back

    my $yes = DBIx::QuickORM::WhereBuilder::SQLAbstract->can_build_where({name => 'Bob'});    # 1

=item ($sql, \@binds) = $wb->build_where($where, $source, $dialect)

=item ($sql, \@binds) = $wb->build_where($where, $source, $dialect, arrays_as => 'or')

Returns the condition as L<SQL::Abstract> writes it, and its binds.

B<Arguments:>

=over 4

=item 1.

$where - Required: A condition in L<SQL::Abstract> syntax.

=item 2.

$source - Required: A L<DBIx::QuickORM::Role::Source>. It is not used.

=item 3.

$dialect - Required: A L<DBIx::QuickORM::Dialect>. The builder uses its quote character.

=back

=over 4

=item * arrays_as => 'in' - Optional: C<'in'> (the default) writes an arrayref of values under a field as C<IN>, and C<'or'> as equalities joined by C<OR>.

=back

    my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::SQLAbstract->build_where(
        {name => {-like => 'B%'}},
        $orm->handle('users')->source,
        $orm->connection->dialect,
    );
    # $sql:   ( "name" LIKE ? )
    # $binds: [['name', 'B%']]

=back

=cut

# The shared SQL builder turns value markers into SQL::Abstract's forms with convert_where(), and keeps one
# SQL::Abstract per quote character and arrays_as mode. It is loaded at first use, since that builder loads this class.
my $SQL_BUILDER;

sub can_build_where { 1 }

sub build_where {
    my $class = shift;
    my ($where, $source, $dialect, %params) = @_;

    my $builder = $SQL_BUILDER //= do { require DBIx::QuickORM::SQLBuilder::SQLAbstract; DBIx::QuickORM::SQLBuilder::SQLAbstract->new };
    my @plain   = $builder->_plain_where($dialect, $where, $params{arrays_as});
    return @plain if @plain;

    my ($sql, @binds) = $builder->sqla($dialect, arrays_as => $params{arrays_as})->where($builder->convert_where($where));
    $sql =~ s/^ WHERE //;
    return ($sql, \@binds);
}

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
