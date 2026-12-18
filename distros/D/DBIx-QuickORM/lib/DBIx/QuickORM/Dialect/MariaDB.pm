package DBIx::QuickORM::Dialect::MariaDB;
use strict;
use warnings;

our $VERSION = '0.000039';

use parent 'DBIx::QuickORM::Dialect::MySQL';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MariaDB - MariaDB dialect.

=head1 DESCRIPTION

The dialect for MariaDB, through L<DBD::MariaDB>. The ORM uses it
to write SQL, bind values, and read the catalog on MariaDB.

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

MariaDB's C<UPDATE ... RETURNING> returns nothing for a row that matched but did not change (MDEV-41113). If you update a row with the values it already has, that looks the same as matching no row. So QuickORM does not use it. After an update, the row is read back in the same request as the write (see L<DBIx::QuickORM::Dialect::MySQL>).

=back

=item $why = $dialect->unsupported

Returns undef if the server is supported. If the server is older than MariaDB
10.5, the first version with C<RETURNING>, it returns a string that says why.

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

Returns MySQL's codes, with these changes:

=for highlighter language=text

    4025    check_violation        (failed CHECK, in place of MySQL's 3819)
    1020    serialization_failure  (record has changed since last read)

=for highlighter language=perl

    my $kind = $mariadb->error_kind(4025, 'HY000');    # 'check_violation'
    my $lost = $mariadb->error_kind(1020, 'HY000');    # 'serialization_failure'

B<NOTES:>

=over 4

=item 1.

At C<repeatable read>, MariaDB 11.6.2 and later raise error 1020 if you write a row that another session changed after your transaction's snapshot (C<innodb_snapshot_isolation>). C<< txn(retry => $n) >> runs the block again when it gets this error.

=back

=back

=cut

sub supports_returning_insert { 1 }
sub unsupported               { $_[0]->_too_old(10_005_000, 'MariaDB 10.5', 'RETURNING') }
sub supports_returning_delete { 1 }
sub db_type_keys              { ('mariadb', 'any_mysql', 'any') }

# supports_returning_update stays false because of https://jira.mariadb.org/browse/MDEV-41113. With that bug,
# UPDATE ... RETURNING leaves matched but unchanged rows out of the result and reports 0 affected rows, so a no-op
# update cannot be told from no match. Updates read their row back through the write and read batch instead. Once
# a release has the fix, enable it for those server versions with a server_version check.

my %NATIVE_KIND = %{DBIx::QuickORM::Dialect::MySQL->native_error_kinds};
delete $NATIVE_KIND{3819};
$NATIVE_KIND{4025} = 'check_violation';
$NATIVE_KIND{1020} = 'serialization_failure';

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the base key, plus the server's host name, port, and socket, the
session's account, and its C<sql_select_limit>. From MariaDB 10.0.5 on, it
also holds the session's active roles.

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
