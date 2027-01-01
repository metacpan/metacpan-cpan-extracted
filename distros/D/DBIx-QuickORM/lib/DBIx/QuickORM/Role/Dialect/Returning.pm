package DBIx::QuickORM::Role::Dialect::Returning;
use strict;
use warnings;

our $VERSION = '0.000042';

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Dialect::Returning - The role composed by dialects whose writes can return rows.

=head1 DESCRIPTION

A dialect composes this role when the database's C<INSERT>, C<UPDATE>, and
C<DELETE> can return the rows they write. C<supports_returning_insert()>,
C<supports_returning_update()>, and C<supports_returning_delete()> return
true, and C<returning_write_sql()> adds the clause that returns the rows.
Compose it in a subclass of L<DBIx::QuickORM::Dialect>.

=head1 SYNOPSIS

=for highlighter language=perl

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::Returning';

    package main;

    my $sql = My::Dialect->returning_write_sql(insert => 'INSERT INTO "users" ("name")', ' VALUES (?)', ['id']);
    # 'INSERT INTO "users" ("name") VALUES (?) RETURNING "id"'

B<NOTES:>

=over 4

=item 1.

If the dialect's own package defines one of these methods, the role leaves that method in place. A method inherited from a parent class is replaced, so the MariaDB dialect defines C<supports_returning_update()> itself to return false.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

Return true.

    my $returning = My::Dialect->supports_returning_insert;    # 1

=item $sql = $dialect->returning_write_sql($kind, $head, $tail, \@fields)

Returns the write C<$head . $tail> with the clause that makes it return
C<\@fields>. The default adds C<RETURNING> and the fields at the end.

B<Arguments:>

=over 4

=item 1.

$kind - Required: C<insert>, C<update>, or C<delete>.

=item 2.

$head - Required: The start of the write: C<INSERT INTO table (columns)>, C<UPDATE table SET ...>, or C<DELETE FROM table>.

=item 3.

$tail - Required: The rest of the write, from C<VALUES> or C<WHERE> on.

=item 4.

\@fields - Required: The field names.

=back

    my $sql = My::Dialect->returning_write_sql(delete => 'DELETE FROM "users"', ' WHERE "id" = ?', ['id']);
    # 'DELETE FROM "users" WHERE "id" = ? RETURNING "id"'

B<NOTES:>

=over 4

=item 1.

A dialect that puts the clause elsewhere overrides this method. SQL Server puts C<OUTPUT> between C<$head> and C<$tail>.

=back

=back

=cut

sub supports_returning_insert { 1 }
sub supports_returning_update { 1 }
sub supports_returning_delete { 1 }

sub returning_write_sql {
    my $self = shift;
    my (undef, $head, $tail, $fields) = @_;
    return "$head$tail RETURNING " . join(', ' => map { $self->quote_identifier($_) } @$fields);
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
