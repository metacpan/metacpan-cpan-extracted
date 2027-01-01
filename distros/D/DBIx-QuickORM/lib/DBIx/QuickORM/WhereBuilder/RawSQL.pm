package DBIx::QuickORM::WhereBuilder::RawSQL;
use strict;
use warnings;

our $VERSION = '0.000042';

use Scalar::Util qw/blessed/;
use DBIx::QuickORM::Util qw/is_sql/;

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::WhereBuilder';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::WhereBuilder::RawSQL - Where builder for conditions written as SQL.

=head1 DESCRIPTION

This where builder handles conditions that you write as SQL, given as an
C<sql()> marker (L<DBIx::QuickORM::Value>) or a plain string. It is the first
builder in the ORM's default C<where_builders> list.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DBIx::QuickORM::Value qw/sql/;

    my $users = $orm->handle('users');

    # Taken
    my $marker = $users->where(sql('id > ?', 10));    # WHERE ( id > ? )
    my $string = $users->where("name LIKE 'B%'");     # WHERE ( name LIKE 'B%' )

    # Declined, left to the next builder
    my $hash = $users->where({name => 'Bob'});

B<NOTES:>

=over 4

=item 1.

A plain string is used as written, with no binds. Never put untrusted input in a plain string, because the input can change what the statement does. Pass values through C<sql()>.

On PostgreSQL and SQL Server, text put into the SQL can also add more statements. It can do so on MySQL and MariaDB too, if multi-statements are on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=item 2.

The SQL is wrapped in parentheses.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $wb->can_build_where($where)

Returns true for a plain string or an C<sql()> marker.

B<Arguments:>

=over 4

=item 1.

$where - Required: The condition given to C<where()> on the handle.

=back

    use DBIx::QuickORM::Value qw/sql/;

    my $raw = 'DBIx::QuickORM::WhereBuilder::RawSQL';

    my $yes = $raw->can_build_where(sql('id > ?', 10));    # 1
    my $no  = $raw->can_build_where({name => 'Bob'});      # 0

=item ($sql, \@binds) = $wb->build_where($where, $source, $dialect)

Returns the SQL in parentheses, and the binds of the marker.

B<Arguments:>

=over 4

=item 1.

$where - Required: A plain string or an C<sql()> marker.

=item 2.

$source - Required: A L<DBIx::QuickORM::Role::Source>. It is not used.

=item 3.

$dialect - Required: A L<DBIx::QuickORM::Dialect>. It is not used.

=back

    my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::RawSQL->build_where(
        sql('id > ?', 10),
        $orm->handle('users')->source,
        $orm->connection->dialect,
    );
    # $sql:   ( id > ? )
    # $binds: [[undef, 10]]

B<NOTES:>

=over 4

=item 1.

The binds are tied to no field.

=item 2.

If C<$where> is an empty string, there is no condition, and it returns C<('', [])>.

=back

=back

=cut

sub can_build_where {
    my $class = shift;
    my ($where) = @_;
    return 1 if defined($where) && !ref($where);
    return is_sql($where);
}

sub build_where {
    my $class = shift;
    my ($where) = @_;
    my ($sql, @binds) = ref($where) ? ($where->value, map { [undef, $_] } @{$where->binds}) : ($where);
    return length($sql) ? ("( $sql )", \@binds) : ('', []);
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
