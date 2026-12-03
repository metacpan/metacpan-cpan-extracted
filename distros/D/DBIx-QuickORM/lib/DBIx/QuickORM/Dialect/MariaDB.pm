package DBIx::QuickORM::Dialect::MariaDB;
use strict;
use warnings;

our $VERSION = '0.000034';

use parent 'DBIx::QuickORM::Dialect::MySQL';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MariaDB - MariaDB dialect.

=head1 DESCRIPTION

The dialect for MariaDB, through L<DBD::MariaDB>. It gives the ORM the SQL,
binding, and catalog queries MariaDB needs.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for a MariaDB server

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$mariadb> above.

=item 2.

This dialect is L<DBIx::QuickORM::Dialect::MySQL> with the few changes below.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class changes. See
L<DBIx::QuickORM::Dialect::MySQL> and L<DBIx::QuickORM::Dialect> for the rest.

=over 4

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_delete

Both return true. C<supports_returning_update()> still returns false.

    my $insert = $mariadb->supports_returning_insert;    # 1
    my $update = $mariadb->supports_returning_update;    # 0

B<NOTES:>

=over 4

=item 1.

MariaDB's C<UPDATE ... RETURNING> leaves out rows that matched without changing (MDEV-41113), so an update that writes the values a row already holds would look like one that matched nothing.

=back

=item $why = $dialect->unsupported

Returns a reason for a server older than MariaDB 10.5, the first version with
C<RETURNING>, and undef otherwise.

    my $old = DBIx::QuickORM::Dialect->for_name('mariadb', '10.4');
    my $why = $old->unsupported;    # 'QuickORM needs MariaDB 10.5 or later for RETURNING, found 10.4.0'

=item @keys = $dialect->db_type_keys

Returns C<mariadb>, then C<any_mysql>, then C<any>.

    my @keys = $mariadb->db_type_keys;    # ('mariadb', 'any_mysql', 'any')

B<NOTES:>

=over 4

=item 1.

The C<mysql> key applies to MySQL only.

=back

=item \%kinds = $dialect->native_error_kinds

Returns MySQL's codes, with MariaDB's code for a failed C<CHECK> (4025) in
place of MySQL's.

    my $kind = $mariadb->error_kind(4025, 'HY000');    # 'check_violation'

=back

=cut

sub supports_returning_insert { 1 }
sub unsupported               { $_[0]->_too_old(10_005_000, 'MariaDB 10.5', 'RETURNING') }
sub supports_returning_delete { 1 }
sub db_type_keys              { ('mariadb', 'any_mysql', 'any') }

# supports_returning_update stays false (inherited from MySQL). MariaDB 13.0.1+ has UPDATE ... RETURNING, but
# https://jira.mariadb.org/browse/MDEV-41113 (open as of 2026-11-28, fix version 13.1 rolling, still present in
# 13.1.2): it leaves matched but unchanged rows out of the result and reports 0 affected rows, ignoring
# CLIENT_FOUND_ROWS, so a no-op update cannot be told from no match. SQLAlchemy's #13575 is blocked on it too.
# Once a release fixes it, make supports_returning_update true for server versions with UPDATE RETURNING and
# the fix (a version check on server_version, no fallback), and update this POD, Manual/Dialects, and tests.

my %NATIVE_KIND = %{DBIx::QuickORM::Dialect::MySQL->native_error_kinds};
delete $NATIVE_KIND{3819};
$NATIVE_KIND{4025} = 'check_violation';

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the MySQL key, with the session's active roles from MariaDB 10.0.5 on.
It leaves out generated invisible primary keys, which MariaDB does not have.

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

=back

=cut

sub _scan_key_columns { $_[0]->server_version >= 10_000_005 ? ('CURRENT_ROLE()') : () }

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
