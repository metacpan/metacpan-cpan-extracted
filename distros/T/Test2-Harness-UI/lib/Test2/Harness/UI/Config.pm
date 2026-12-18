package Test2::Harness::UI::Config;
use strict;
use warnings;

our $VERSION = '0.001001';

use Carp qw/croak/;

# Seconds a connection may sit idle before the ORM pings it ahead of the next
# query, and connects again if the ping fails. Long enough that a busy process
# never pings, and well under the idle timeouts of servers, proxies, and
# firewalls that drop quiet connections.
use constant PING_AFTER => 30;

use Object::HashBase qw{
    +_orm
    <dbi_dsn <dbi_user <dbi_pass
    <single_user <single_run <no_upload
    <show_user
    <email
    <legacy_uuid_lookup
    <multi_statements
};

sub init {
    my $self = shift;

    croak "'dbi_dsn' is a required attribute"
        unless defined $self->{+DBI_DSN};

    croak "'dbi_user' is a required attribute"
        unless defined $self->{+DBI_USER};

    croak "'dbi_pass' is a required attribute"
        unless defined $self->{+DBI_PASS};

    croak "The UI connects to MySQL through DBD::MariaDB only. Start the DSN with 'dbi:MariaDB:' instead of 'dbi:mysql:'"
        if $self->{+DBI_DSN} =~ m/^dbi:mysql:/i;

    $self->{+SHOW_USER}          //= 0;
    $self->{+LEGACY_UUID_LOOKUP} //= $self->{+DBI_DSN} =~ m/^dbi:MariaDB:/i ? 1 : 0;
}

sub connect { $_[0]->orm->connection->dbh }

sub disconnect {
    my $self = shift;
    my $orm  = $self->{+_ORM} or return;
    $orm->disconnect;
}

sub orm {
    my $self = shift;
    return $self->{+_ORM} if $self->{+_ORM};

    require Test2::Harness::UI::ORM;

    my ($dsn, $user, $pass) = @{$self}{+DBI_DSN, +DBI_USER, +DBI_PASS};
    my @multi = defined($self->{+MULTI_STATEMENTS}) ? (multi_statements => $self->{+MULTI_STATEMENTS}) : ();

    # Every time is stored in UTC. PostgreSQL fills in its defaults in the session zone.
    return $self->{+_ORM} = Test2::Harness::UI::ORM->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, time_zone => 'UTC', ping_after => PING_AFTER, @multi)
        unless $dsn =~ m/^dbi:SQLite:/i;

    # Several processes write to one SQLite file: the web server, importers, and yath itself.
    return $self->{+_ORM} = Test2::Harness::UI::ORM->new(
        connect => sub {
            require DBI;
            my $dbh = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1, PrintError => 0});
            $dbh->do('PRAGMA busy_timeout = 30000');
            $dbh->do('PRAGMA journal_mode = WAL');
            return $dbh;
        },
        ping_after => PING_AFTER,
        @multi,
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Config - UI configuration, and its database connection.

=head1 DESCRIPTION

The settings the UI and its tools share, and the ORM over their database.

=head1 SYNOPSIS

    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn  => 'dbi:Pg:dbname=yath_ui',
        dbi_user => 'yath',
        dbi_pass => '',
    );

    my $orm = $config->orm;
    my $run = $orm->find(runs => $run_id);

For upgrading an install or code from older releases, see
L<Test2::Harness::UI::Manual::Upgrading>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = Test2::Harness::UI::Config->new(dbi_dsn => $dsn, dbi_user => $user, dbi_pass => $pass, %OPTS)

Builds the configuration. It croaks if C<dbi_dsn>, C<dbi_user>, or
C<dbi_pass> is missing.

B<Arguments:>

=over 4

=item * dbi_dsn => $dsn - Required: The DBI DSN of the database.

=item * dbi_user => $user - Required: The database user, C<''> for none.

=item * dbi_pass => $pass - Required: The database password, C<''> for none.

=item * single_user => $bool - Optional: Every request acts as the C<root> user, and the login and user pages are off.

=item * single_run => $bool - Optional: The UI shows only the one run in its database, with no dashboard and no uploads.

=item * no_upload => $bool - Optional: Hides the upload link.

=item * show_user => $bool - Optional: Shows the user column in run lists even with C<single_user>. Defaults to 0.

=item * email => $address - Optional: The From address of email verification codes.

=item * legacy_uuid_lookup => $bool - Optional: Overrides the default of C<legacy_uuid_lookup()>.

=item * multi_statements => 1 | 0 | 'auto' - Optional: Turns on multi-statements for MySQL, MariaDB, and Percona. Each write and the read-back of its row then go to the server in one request, saving round trips. The default is off. With C<'auto'>, multi-statements are used where the server allows them. With 1, connecting fails if the server refuses them. On some deployments, connections have lost multi-statements after a few hours, and every write then failed with an SQL syntax error near C<BEGIN>. If you see those errors, set this to 0.

=back

=item $dsn = $config->dbi_dsn

=item $user = $config->dbi_user

=item $pass = $config->dbi_pass

Return the DSN, user, and password given to C<new()>.

=item $bool = $config->single_user

=item $bool = $config->single_run

=item $bool = $config->no_upload

=item $bool = $config->show_user

Return the flags given to C<new()>.

=item $setting = $config->multi_statements

Returns the C<multi_statements> setting given to C<new()>, or undef if it was not given.

=item $address = $config->email

Returns the From address for email verification codes, or undef if none was given.

=item $orm = $config->orm

Returns the L<Test2::Harness::UI::ORM>, connecting on the first call. A forked
child gets a connection of its own when it first uses it.

=item $dbh = $config->connect

Returns the ORM's database handle.

=item $config->disconnect

Closes the ORM's connection. The ORM stays, and its next query connects again.

=item $bool = $config->legacy_uuid_lookup

Returns true if ids from outside, such as URLs and API keys, are looked up
again as an older MySQL install showed them when they match nothing (see
L<Test2::Harness::UI::UUID>). It defaults to on for C<dbi:MariaDB:> DSNs and
off for the others.

=back

=head1 NOTES

=over 4

=item 1.

The DSN may name PostgreSQL (C<dbi:Pg:>), MySQL or MariaDB (C<dbi:MariaDB:>), or SQLite (C<dbi:SQLite:>). C<new()> croaks for C<dbi:mysql:>.

=item 2.

SQLite connections wait up to 30 seconds for a lock, and use write-ahead logging. QuickORM turns foreign keys on.

=item 3.

Times are stored in UTC on every database. Database sessions run in UTC, and SQLite fills in UTC times.

=item 4.

Before a query outside a transaction, the ORM pings a connection that sat idle 30 seconds or more, or whose last query failed, and connects again if the ping fails. It never pings or connects again inside a transaction.

=item 5.

If the database drops a connection, the next query on it fails, so one request or one importer poll fails and the next one connects again. Importing a run, by the importer or by yath, connects again and retries the write.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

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
