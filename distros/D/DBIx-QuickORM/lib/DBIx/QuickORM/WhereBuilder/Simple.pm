package DBIx::QuickORM::WhereBuilder::Simple;
use strict;
use warnings;

our $VERSION = '0.000038';

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::WhereBuilder';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::WhereBuilder::Simple - Fast equality conditions.

=head1 DESCRIPTION

This where builder handles a hashref of field names to plain values. The
condition is that each field equals its value. It writes the same SQL as
L<DBIx::QuickORM::WhereBuilder::SQLAbstract>, without loading
L<SQL::Abstract>. It is the second builder in the ORM's default C<where_builders> list.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $users = $orm->handle('users');

    # Taken
    my $bob  = $users->where({name => 'Bob'});                    # WHERE ( "name" = ? )
    my $both = $users->where({name => 'Bob', email => undef});    # WHERE ( ( "email" IS NULL AND "name" = ? ) )
    my $qual = $users->where({'users.name' => 'Bob'});            # WHERE ( "users"."name" = ? )

    # Declined, left to the next builder
    my $like = $users->where({name => {-like => 'B%'}});    # a value is a reference
    my $or   = $users->where({-or => [{name => 'Bob'}]});    # a key is not a field name

B<NOTES:>

=over 4

=item 1.

If a value is undef, the condition is C<IS NULL>.

=item 2.

Value markers are references, so this builder declines them.

=item 3.

L<SQL::Abstract> writes the doubled parentheses. This builder writes them too, so both builders write the same statement.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $wb->can_build_where($where)

Returns true for a hashref whose keys are C<field> or C<table.field> and whose values
are not references.

B<Arguments:>

=over 4

=item 1.

$where - Required: The condition given to C<where()> on the handle.

=back

    my $simple = 'DBIx::QuickORM::WhereBuilder::Simple';

    my $yes = $simple->can_build_where({'users.name' => 'Bob'});       # 1
    my $no  = $simple->can_build_where({-or => [{name => 'Bob'}]});    # 0

=item ($sql, \@binds) = $wb->build_where($where, $source, $dialect)

Returns the conditions joined with C<AND>. The fields are sorted and quoted
through the dialect.

B<Arguments:>

=over 4

=item 1.

$where - Required: A hashref this builder can build.

=item 2.

$source - Required: A L<DBIx::QuickORM::Role::Source>. It is not used.

=item 3.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

    my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::Simple->build_where(
        {name => 'Bob', email => undef},
        $orm->handle('users')->source,
        $orm->connection->dialect,
    );
    # $sql:   ( ( "email" IS NULL AND "name" = ? ) )
    # $binds: [['name', 'Bob']]

B<NOTES:>

=over 4

=item 1.

If C<$where> is an empty hashref, there is no condition, and it returns C<('', [])>.

=back

=back

=cut

sub can_build_where {
    my $class = shift;
    my ($where) = @_;
    return 0 unless ref($where) eq 'HASH';

    for my $key (keys %$where) {
        return 0 if ref($where->{$key}) || $key !~ m/^\w+(?:\.\w+)?\z/;
    }

    return 1;
}

sub build_where {
    my $class = shift;
    my ($where, $source, $dialect) = @_;

    my (@sql, @binds);
    for my $key (sort keys %$where) {
        my $name  = join '.' => map { $dialect->quote_identifier($_) } split m/\./, $key;
        my $value = $where->{$key};
        if (defined $value) {
            push @sql   => "$name = ?";
            push @binds => [$key => $value];
        }
        else {
            push @sql => "$name IS NULL";
        }
    }

    return ('', []) unless @sql;

    # Use the parentheses that SQL::Abstract wraps around the clauses, so both WHERE builders produce the same
    # statement.
    return (@sql == 1 ? "( $sql[0] )" : '( ( ' . join(' AND ' => @sql) . ' ) )', \@binds);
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
