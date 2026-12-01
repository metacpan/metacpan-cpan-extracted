package DBIx::QuickORM::Dialect::MariaDB;
use strict;
use warnings;

our $VERSION = '0.000033';

use parent 'DBIx::QuickORM::Dialect::MySQL';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MariaDB - MariaDB dialect.

=head1 DESCRIPTION

MariaDB through L<DBD::MariaDB>. It inherits everything from
L<DBIx::QuickORM::Dialect::MySQL> except C<RETURNING> on C<INSERT> and
C<DELETE>, which MariaDB has, its code for a failed C<CHECK>, and the session
values its scan cache key adds (roles, but no generated invisible primary
keys).

=head1 SYNOPSIS

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for a MariaDB server

=head1 PUBLIC METHODS

=over 4

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_delete

True. C<UPDATE> does not use C<RETURNING> (inherited, false). MariaDB 13.0.1
added C<UPDATE ... RETURNING>, but it leaves out rows that matched without
changing (MDEV-41113), so an update that writes the values a row already holds
would look like one that matched nothing.

=item @keys = $dialect->db_type_keys

C<mariadb>, then C<any_mysql>, then C<any>. C<mysql> is MySQL's alone.

=item \%kinds = $dialect->native_error_kinds

MySQL's codes, with MariaDB's code for a failed C<CHECK> (4025) in place of
MySQL's.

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

=item @sql = $dialect->_scan_key_columns

C<CURRENT_ROLE()> from MariaDB 10.0.5, which has roles but not MySQL's
generated invisible primary keys.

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
