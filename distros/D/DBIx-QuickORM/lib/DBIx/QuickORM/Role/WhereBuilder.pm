package DBIx::QuickORM::Role::WhereBuilder;
use strict;
use warnings;

our $VERSION = '0.000033';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::WhereBuilder - The interface a handle's WHERE is rendered through.

=head1 DESCRIPTION

The SQL builder renders a handle's C<where> through a chain of where
builders: the first whose C<can_build_where> is true builds it. The chain is
the ORM's C<where_builders>, or the handle's when set. The default chain is
L<DBIx::QuickORM::WhereBuilder::RawSQL>,
L<DBIx::QuickORM::WhereBuilder::Simple>, then
L<DBIx::QuickORM::WhereBuilder::SQLAbstract>, which takes everything.

With the default SQL builder, a C<where> that every builder in the chain
declines croaks.

Only the C<WHERE> goes through the chain. C<having> and C<order_by> do not.

A where builder is a class or an object, and its methods are called on it as
given.

A handle's C<and> and C<or> combine its C<where> in the SQL builder's syntax
(C<combine_where>). A shape only your builder knows reaches it whole only
through C<where>.

=head1 SYNOPSIS

A builder that takes C<< {ids => \@ids} >>. An empty list matches no rows.
A shape that let an empty list fall through to another builder could render
no C<WHERE> at all, and an C<update> or C<delete> would then touch every row.


    package My::WhereBuilder::Ids;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::WhereBuilder';

    sub can_build_where {
        my ($class, $where) = @_;
        return 0 unless ref($where) eq 'HASH' && keys(%$where) == 1 && ref($where->{ids}) eq 'ARRAY';
        return !grep { !defined($_) || ref($_) || !m/^\d+\z/ } @{$where->{ids}};    # every id a plain integer
    }

    sub build_where {
        my ($class, $where, $source, $dialect) = @_;
        my @ids = @{$where->{ids}};
        return ('1 = 0', []) unless @ids;    # no ids match no rows, never every row

        my $id = $dialect->quote_identifier('id');    # assumes the key field is named id
        my $in = join ', ' => map { '?' } @ids;
        return ("$id IN ($in)", [map { ['id', $_] } @ids]);    # each bound as the id field
    }

    package main;

    # first in the ORM's chain, the defaults after it
    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => [
            'My::WhereBuilder::Ids',
            'DBIx::QuickORM::WhereBuilder::RawSQL',
            'DBIx::QuickORM::WhereBuilder::Simple',
            'DBIx::QuickORM::WhereBuilder::SQLAbstract',
        ],
    );

    # SELECT ... FROM "users" WHERE "id" IN (?, ?)
    my @users = $orm->handle('users')
        ->where({ids => [1, 3]})
        ->all;

    # any other where falls through to the defaults
    my @bobs = $orm->handle('users')
        ->where({name => 'Bob'})
        ->all;

A handle can take its own chain instead of the ORM's:

    my $by_id = $orm->handle('users')->where_builders(['My::WhereBuilder::Ids']);

    my @rows = $by_id->where({ids => [1, 3]})->all;

=head1 REQUIRED METHODS

The L</SYNOPSIS> builder shows both.

=over 4

=item $bool = $builder->can_build_where($where)

True when this builder renders C<$where>. The chain asks each builder in
order until one says true, for every C<where> built, so keep it cheap.

=item ($sql, \@binds) = $builder->build_where($where, $source, $dialect)

The condition without the C<WHERE> keyword, or an empty string for none, and
its binds. Binds are C<[$field, $value]> pairs as
L<DBIx::QuickORM::Role::SQLBuilder> describes them. C<$source> is a
L<DBIx::QuickORM::Role::Source> and C<$dialect> a L<DBIx::QuickORM::Dialect>.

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
