package DBIx::QuickORM::Dialect::MariaDB;
use strict;
use warnings;

our $VERSION = '0.000042';

use parent 'DBIx::QuickORM::Dialect::MySQL';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# Returning supplies supports_returning_insert(), supports_returning_delete() and returning_write_sql(). This class
# defines its own supports_returning_update().
with 'DBIx::QuickORM::Role::Dialect::Returning';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MariaDB - MariaDB dialect.

=head1 DESCRIPTION

The dialect for MariaDB, through L<DBD::MariaDB> or L<DBD::mysql>. The ORM uses it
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

MariaDB's C<UPDATE ... RETURNING> returns nothing for a row that already holds the new values (MDEV-41113). Such a row cannot be told from a missing row, so the ORM does not use C<RETURNING> on C<UPDATE>. After an update, it reads the row back with a second query.

=back

=item $sql = $dialect->upsert_value_sql($field)

Returns C<VALUES(`field`)>, because MariaDB has no row alias. C<upsert_sql()>
adds no row alias either.

    my $name = $mariadb->upsert_value_sql('name');    # VALUES(`name`)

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

sub unsupported   { $_[0]->_too_old(10_005_000, 'MariaDB 10.5', 'RETURNING') }
sub db_type_keys  { ('mariadb', 'any_mysql', 'any') }
sub _upsert_alias { undef }

# On MariaDB, UPDATE ... RETURNING leaves out rows that matched but did not change, and reports 0 affected rows. An
# update that changes nothing then looks like one that matched no row (https://jira.mariadb.org/browse/MDEV-41113). So
# this method returns false, and an updated row is read back with a SELECT. When a release has the fix, enable it for
# those versions with a server_version() check. The method is defined here because the role would otherwise replace the
# false value inherited from MySQL with true.
sub supports_returning_update { 0 }

# MariaDB stores JSON as LONGTEXT, so no column has the JSON type that MySQL's text_columns() looks for in every result.
sub text_columns { () }

my %NATIVE_KIND = %{DBIx::QuickORM::Dialect::MySQL->native_error_kinds};
delete $NATIVE_KIND{3819};
$NATIVE_KIND{4025} = 'check_violation';
$NATIVE_KIND{1020} = 'serialization_failure';

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the base key, plus the server's host name, port, and socket, the
session's account, and its active roles.

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

=back

=cut

sub _isolation_variable { $_[0]->server_version >= 11_001_001 ? 'transaction_isolation' : 'tx_isolation' }

sub _extra_key_columns { 'CURRENT_ROLE()' }

=pod

=over 4

=item \%tables = $dialect->scan($dbh)

Returns the records of all tables, in the form documented under C<scan()> in
L<DBIx::QuickORM::Dialect>. A field that was created as C<JSON> has the type
C<json> there, although MariaDB reports it as C<longtext>.

    my $tables = $dialect->scan($dbh);
    my $type   = $tables->{users}->{fields}->{prefs}->{type};    # 'json'

B<NOTES:>

=over 4

=item 1.

MariaDB creates a C<JSON> field as C<longtext> with a C<json_valid()> check. The scan finds the field by that check.

=item 2.

A field of a view stays C<longtext>. So does a field with another check than C<json_valid()> alone, and any field when the account has grants on single tables only, since MariaDB hides the checks from it. Name the type of such a field with C<types> (L<DBIx::QuickORM::Manual::ScanOverrides/types>).

=item 3.

C<scan_temp()> reports C<longtext> too. Create the temporary table from a block or a hashref of columns that gives the field the type C<JSON> (C<temp_table()> in L<DBIx::QuickORM>).

=back

=back

=cut

sub scan {
    my $self   = shift;
    my ($dbh)  = @_;
    my $tables = $self->SUPER::scan(@_);

    my $json   = $self->field_facts('json');
    my $checks = $self->_rows($dbh, "SELECT TABLE_NAME, CHECK_CLAUSE FROM information_schema.CHECK_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE() AND CHECK_CLAUSE LIKE 'json_valid(%'");
    for my $row (@$checks) {
        my ($table, $check) = @$row;
        my ($q, $field) = $check =~ m/^json_valid\(([`"])(.+)\1\)\z/s or next;    # double quotes under ANSI_QUOTES
        $field =~ s/$q$q/$q/g;
        my $f = $tables->{$table} ? $tables->{$table}->{fields}->{$field} : undef;
        %$f = (%$f, %$json) if $f && $f->{type} eq 'longtext';
    }

    # MariaDB adds a declared ROW END column to every key of its table. The database is asked for these columns only
    # when a key holds a generated column.
    my $ends;
    for my $name (keys %$tables) {
        my $t    = $tables->{$name};
        my @keys = grep { $_ } $t->{pk}, @{$t->{unique}};
        next unless grep { $t->{fields}->{$_}->{db_refuses_value} } map { @$_ } @keys;
        $ends //= {map { @$_ } @{$self->_rows($dbh, "SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND GENERATION_EXPRESSION = 'ROW END'")}};
        my $end = $ends->{$name} // next;
        @$_ = grep { $_ ne $end } @$_ for @keys;
    }
    return $tables;
}

sub db_type_map {
    my $self    = shift;
    my $version = $self->server_version // 0;
    my $map     = $self->SUPER::db_type_map;
    my $types   = $map->{db_types};

    $types->{inet6} = {category => 'network', affinity => 'string'};
    $types->{inet4} = {category => 'network', affinity => 'string'} if $version >= 10_010_000;
    if ($version >= 10_007_000) {
        $types->{uuid} = {category => 'uuid', affinity => 'string'};
        $map->{common_map}->{uuid} = 'uuid';
    }

    $types->{xmltype} = {category => 'xml', affinity => 'string', no_key => 1} if $version >= 12_003_000;
    delete @{$types}{qw/vector geomcollection/};    # MariaDB has no geomcollection, and its vector differs from MySQL's
    $types->{point}  = {category => 'geometry', affinity => 'string'};
    $types->{vector} = {category => 'vector',   affinity => 'string', args => ['size'], needs => 1, max_size => 16_383} if $version >= 11_007_000;
    return $map;
}

DBIx::QuickORM::Registry::Dialect->register();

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
