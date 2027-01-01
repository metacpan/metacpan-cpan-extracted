package DBIx::QuickORM::Role::WhereBuilder;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::WhereBuilder - The role composed by where builders.

=head1 DESCRIPTION

A where builder turns a handle's C<where> into SQL. The chain of where
builders on the ORM decides which builder renders each form of C<where>. Compose this role to add a form of your own.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

With the default chain, each C<where> below reaches the builder named in its comment:

=for highlighter language=perl

    use DBIx::QuickORM::Value qw/sql/;

    my $users = $orm->handle('users');

    my $marker = $users->where(sql('id > ?', 10));                  # RawSQL
    my $string = $users->where("name LIKE 'B%'");                   # RawSQL
    my $equal  = $users->where({name => 'Bob', email => undef});    # Simple
    my $like   = $users->where({name => {-like => 'B%'}});          # SQLAbstract
    my $any    = $users->where([{name => 'Bob'}, {id => 1}]);       # SQLAbstract

A builder for C<< {ids => \@ids} >>:

    package My::WhereBuilder::Ids;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::WhereBuilder';

    sub can_build_where {
        my ($class, $where) = @_;
        return 0 unless ref($where) eq 'HASH' && keys(%$where) == 1 && ref($where->{ids}) eq 'ARRAY';
        return !grep { !defined($_) || ref($_) || !m/^[0-9]+\z/ } @{$where->{ids}};    # true only if every id is a plain integer
    }

    sub build_where {
        my ($class, $where, $source, $dialect) = @_;
        my @ids = @{$where->{ids}};
        return ('1 = 0', []) unless @ids;    # with no ids, match no rows, never every row

        my $id = $dialect->quote_identifier('id');
        my $in = join ', ' => map { '?' } @ids;
        return ("$id IN ($in)", [map { ['id', $_] } @ids]);
    }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => [
            'My::WhereBuilder::Ids',
            'DBIx::QuickORM::WhereBuilder::RawSQL',
            'DBIx::QuickORM::WhereBuilder::Simple',
            'DBIx::QuickORM::WhereBuilder::SQLAbstract',
        ],
    );

    my @users = $orm->handle('users')->where({ids => [1, 3]})->all;    # WHERE "id" IN (?, ?)
    my @bobs  = $orm->handle('users')->where({name => 'Bob'})->all;    # Simple takes it

A handle can use its own chain instead of the ORM's:

    my @rows = $orm->handle('users')
        ->where_builders(['My::WhereBuilder::Ids'])
        ->where({ids => [1, 3]})
        ->all;

B<NOTES:>

=over 4

=item 1.

The first builder whose C<can_build_where()> returns true renders the C<where>.

=item 2.

Croaks if no builder in the chain takes the C<where>.

=item 3.

Only C<where> goes through the chain. C<having> and C<order_by> do not.

=item 4.

A builder is a class or an object. The chain calls the methods on it as given.

=item 5.

C<and()> and C<or()> on a handle combine conditions in the syntax of the SQL builder. Pass a form that only your builder accepts to C<where()>, not to C<and()> or C<or()>.

=item 6.

When a custom form selects nothing, such as C<< {ids => []} >>, the builder must return a false condition, never an empty string. An empty string means no WHERE, so C<update()> or C<delete()> would touch every row.

=back

=head1 ATTRIBUTES AND METHODS

=head2 REQUIRED METHODS

=over 4

=item $bool = $wb->can_build_where($where)

Returns true if this builder renders C<$where>.

B<Arguments:>

=over 4

=item 1.

$where - Required: The handle's C<where>, in any form.

=back

    my $yes = My::WhereBuilder::Ids->can_build_where({ids => [1, 3]});    # true
    my $no  = My::WhereBuilder::Ids->can_build_where({name => 'Bob'});    # false

B<NOTES:>

=over 4

=item 1.

C<can_build_where()> runs for every C<where> built, so keep it cheap.

=back

=item ($sql, \@binds) = $wb->build_where($where, $source, $dialect, arrays_as => $as)

Returns the condition, without the C<WHERE> keyword, and its binds.

B<Arguments:>

=over 4

=item 1.

$where - Required: A C<where> for which C<can_build_where()> returned true.

=item 2.

$source - Required: A L<DBIx::QuickORM::Role::Source>.

=item 3.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

=over 4

=item * arrays_as => $as - Optional: Controls how an arrayref of values for one field is written. It is C<'in'> or C<'or'>. A builder with no such form ignores it.

=back

    my ($sql, $binds) = My::WhereBuilder::Ids->build_where(
        {ids => [1, 3]},
        $orm->handle('users')->source,
        $orm->connection->dialect,
    );
    # $sql:   "id" IN (?, ?)
    # $binds: [['id', 1], ['id', 3]]

B<NOTES:>

=over 4

=item 1.

Return an empty string for no condition.

=item 2.

Each bind is C<[$field, $value]>. The value is bound with the type of that field. If the field is undef, the value is bound without a type.

=back

=back

=cut

requires qw/can_build_where build_where/;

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
