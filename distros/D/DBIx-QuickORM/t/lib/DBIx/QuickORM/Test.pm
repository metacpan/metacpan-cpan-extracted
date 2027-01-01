package DBIx::QuickORM::Test;
use strict;
use warnings;

use Config qw/%Config/;
use Test2::API qw/context/;
use Test2::IPC qw/cull/;
use Test2::Tools::Basic qw/fail skip_all/;
use Test2::Tools::Mock qw/mock/;
use Test2::Tools::Subtest qw/subtest_buffered/;

use Exporter qw/import/;
our @EXPORT    = qw/do_for_all_dbs/;
our @EXPORT_OK = qw/closed_port db_sets do_for_tcp_dbs free_port on_execute skip_dbs pg_extension_works/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test - Run a test block against every available database.

=head1 DESCRIPTION

Runs a block once per database set, each set in its own child process and
its own buffered subtest. The sets are SQLite and DuckDB (database files in a
temporary directory), the PostgreSQL, MariaDB, MySQL, and Percona servers
found on C<$PATH>, and every install under
F<~/dbs/E<lt>engineE<gt>-E<lt>versionE<gt>/bin> for the engines
C<postgresql>, C<mariadb>, C<mysql>, and C<percona>. A set that cannot run
here is skipped.

Every database comes from L<Test2::Tools::QuickDB>, loaded only in the child
after the install's F<bin> is put first in C<$PATH>, because QuickDB finds
its server programs when it loads. Test files must not load L<DBIx::QuickDB>
themselves. MySQL-family sets connect through L<DBD::MariaDB>. With
C<AUTHOR_TESTING> or C<AUTOMATED_TESTING>, the newest server of each kind also
runs through L<DBD::mysql>. Set C<QORM_TEST_DBD_MYSQL> to run every MySQL-family
set through L<DBD::mysql> instead.

=head1 SYNOPSIS

    use Test2::V0;
    use lib 't/lib';
    use DBIx::QuickORM::Test;

    do_for_all_dbs {
        my ($db, $set) = @_;
        my $dbh = $db->connect;
        ok($dbh->do('SELECT 1'), "works on $set->{name}");
    };

    done_testing;

=head1 EXPORTS

=over 4

=item do_for_all_dbs { my ($db, $set) = @_; ... }

Runs the block for every set from C<db_sets>, at most
C<QORM_TEST_CONCURRENCY> (default 4) at a time, and returns when all are
done. C<$db> is a started L<DBIx::QuickDB> driver instance. A child that
exits abnormally is a failure. Where C<fork> is only emulated, skips the
sets with C<skip_dbs>.

=cut

sub do_for_all_dbs(&) {
    my ($code) = @_;
    return _for_sets($code, 0, db_sets());
}

=pod

=item do_for_tcp_dbs { my ($db, $set) = @_; ... }

Runs the block once for each PostgreSQL and MySQL-family set, in a child
process, with each server listening on a free TCP port on 127.0.0.1 as well
as on its unix socket. C<< $set->{tcp} >> holds C<dsn>, C<user>, and C<pass>
for a host-and-port connection.

QuickDB starts MySQL and Percona with C<--skip-grant-tables>, which turns
networking off. For those servers, C<do_for_tcp_dbs()> gives root@localhost
an empty password, creates the user C<qorm> for 127.0.0.1, and restarts the
server without that flag.

=cut

sub do_for_tcp_dbs(&) {
    my ($code) = @_;
    my @picked = db_sets();
    my @sets   = grep { $_->{family} =~ m/^(?:PostgreSQL|MariaDB|MySQL)\z/ } @picked;
    return skip_dbs('None of the database sets is a server') if @picked && !@sets;
    return _for_sets($code, 1, @sets);
}

=pod

=item $port = free_port()

Returns a TCP port on 127.0.0.1 that was free a moment ago. The port is
closed when the call returns, so a connection to it is refused unless another
process takes it first.

=cut

sub free_port {
    require IO::Socket::INET;
    my $sock = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1) or die "Could not find a free port: $!";
    my $port = $sock->sockport;
    close($sock);
    return $port;
}

=pod

=item ($port, $guard) = closed_port()

Returns a TCP port on 127.0.0.1 that refuses connections, and the socket that
holds it. The socket is bound but never listens, so no other process can take
the port while C<$guard> lives.

=cut

sub closed_port {
    require IO::Socket::INET;
    my $sock = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp') or die "Could not bind a port: $!";
    return ($sock->sockport, $sock);
}

sub _for_sets {
    my ($code, $tcp, @sets) = @_;

    return skip_dbs("database sets each need a real child process") if $Config{d_pseudofork};

    my $max = $ENV{QORM_TEST_CONCURRENCY} || 4;
    my %running;
    for my $set (@sets) {
        _reap(\%running, $max - 1);
        my $pid = fork // die "Could not fork: $!";
        _run_set($code, $set, $tcp) unless $pid;
        $running{$pid} = $set->{name};
    }
    _reap(\%running, 0);

    return;
}

=pod

=item skip_dbs($reason)

Skips the database sets: the whole test when it has emitted no results yet,
otherwise one skipped result, so the tests already run keep a valid plan.

=cut

sub skip_dbs {
    my ($reason) = @_;
    my $ctx = context();
    unless ($ctx->hub->count) {
        $ctx->release;
        skip_all $reason;
    }
    $ctx->skip('database sets', $reason);
    $ctx->release;
    return;
}

=pod

=item $bool = pg_extension_works($dbh, $name)

True when PostgreSQL can create the extension: tried in a transaction that is
rolled back. Listed in C<pg_available_extensions> is not enough, since a
server may ship an extension's control file without its library.

=cut

sub pg_extension_works {
    my ($dbh, $name) = @_;
    return 0 unless $dbh->selectrow_array('SELECT 1 FROM pg_available_extensions WHERE name = ?', undef, $name);

    local $dbh->{RaiseError} = 1;
    local $dbh->{PrintError} = 0;
    $dbh->begin_work;
    my $ok = eval { $dbh->do('CREATE EXTENSION IF NOT EXISTS ' . $dbh->quote_identifier($name)); 1 };
    $dbh->rollback;
    return $ok ? 1 : 0;
}

=pod

=item @sets = db_sets()

Every set, as hashrefs with C<name>, C<driver> (the QuickDB driver),
C<family> (C<PostgreSQL>, C<MariaDB>, C<MySQL>, C<SQLite>, or C<DuckDB>), and
C<bin> (undef for the C<$PATH> sets). C<QORM_TEST_SETS>, a comma-separated
list of names or families, narrows them.

=cut

my %FAMILY = (
    SQLite     => 'SQLite',
    DuckDB     => 'DuckDB',
    PostgreSQL => 'PostgreSQL',
    MariaDB    => 'MariaDB',
    MySQLCom   => 'MySQL',
    Percona    => 'MySQL',
);

my %ENGINE = (postgresql => 'PostgreSQL', mariadb => 'MariaDB', mysql => 'MySQLCom', percona => 'Percona');

# The default driver for each family that has a choice.
my %DBD = (MariaDB => 'DBD::MariaDB', MySQL => 'DBD::MariaDB');

# 'mysql-26.10' sorts after 'mysql-26.7'. A server found in PATH has no version, and sorts first.
sub _set_version { $_[0]->{name} =~ m/-(\d+)\.(\d+)\z/ ? $1 * 1000 + $2 : 0 }

sub db_sets {
    my @sets = map { {name => lc($_), driver => $_, family => $FAMILY{$_}, bin => undef} } qw/SQLite DuckDB PostgreSQL MariaDB MySQLCom Percona/;

    for my $bin ($ENV{HOME} ? glob("$ENV{HOME}/dbs/*/bin") : ()) {
        my ($name, $engine) = $bin =~ m{/(([a-z]+)-[\d.]+)/bin$} or next;
        my $driver = $ENGINE{$engine} or next;
        push @sets => {name => $name, driver => $driver, family => $FAMILY{$driver}, bin => $bin};
    }

    # DBD::mysql gets the newest server of each kind. QORM_TEST_DBD_MYSQL runs every server of the family through it.
    if ($ENV{QORM_TEST_DBD_MYSQL}) {
        $_->{dbd} = 'DBD::mysql' for grep { $DBD{$_->{family}} } @sets;
    }
    elsif ($ENV{AUTHOR_TESTING} || $ENV{AUTOMATED_TESTING}) {
        my %newest;
        for my $set (sort { _set_version($a) <=> _set_version($b) } grep { $DBD{$_->{family}} } @sets) {
            $newest{$set->{driver}} = $set;
        }
        push @sets => map { { %{$newest{$_}}, name => "$newest{$_}->{name}-dbd_mysql", dbd => 'DBD::mysql' } } sort keys %newest;
    }

    my %want = map { lc($_) => 1 } split m/\s*,\s*/, $ENV{QORM_TEST_SETS} // '';
    return @sets unless %want;
    return grep { $want{lc $_->{name}} || $want{lc $_->{family}} } @sets;
}

=pod

=item $guard = on_execute { my ($sql) = @_; ... }

Calls the block with the SQL of every statement just before it executes,
prepared or cached, until C<$guard> is freed.

=back

=cut

sub on_execute(&) {
    my ($code) = @_;
    return mock 'DBI::st' => (
        around => [
            execute => sub {
                my $orig = shift;
                $code->($_[0]->{Statement});
                return $orig->(@_);
            },
        ],
    );
}

sub _reap {
    my ($running, $limit) = @_;

    while (keys %$running > $limit) {
        my $pid = waitpid(-1, 0);
        if ($pid < 0) {
            fail("$_: database child was lost") for values %$running;
            %$running = ();
            last;
        }
        my $name = delete $running->{$pid} // next;
        fail("$name: database child exited with wait status $?") if $?;
    }

    cull();
}

sub _run_set {
    my ($code, $set, $tcp) = @_;

    # Children inherit the parent's random seed, and temporary names would collide.
    srand();

    # QuickDB's 10s start timeout is too short for MariaDB on slow, busy smokers.
    $ENV{QDB_START_TIMEOUT} //= 60;

    $ENV{PATH} = "$set->{bin}:$ENV{PATH}" if $set->{bin};

    my %spec = (driver => $set->{driver}, fast_destroy => 1);
    my $dbd  = $spec{dbd_driver} = $set->{dbd} // $DBD{$set->{family}};
    delete $spec{dbd_driver} unless $dbd;

    my $ok = eval {
        require Test2::Tools::QuickDB;
        my $port = $tcp ? _tcp_spec($set, \%spec) : undef;
        subtest_buffered $set->{name} => sub {
            # QuickDB's viable() ignores the dbd_driver asked for, and passes when either driver is installed.
            skip_all "$dbd is not installed" if $dbd && !eval "require $dbd; 1";
            my $db = Test2::Tools::QuickDB::get_db_or_skipall(\%spec);
            $set->{tcp} = _tcp_login($db, $set, $port) if $tcp;
            require DBIx::QuickORM::Dialect;
            my $why = DBIx::QuickORM::Dialect->for_dbh($db->connect)->unsupported;
            skip_all $why if $why;
            $code->($db, {%$set});
        };
        1;
    };
    warn $@ unless $ok;
    exit($ok ? 0 : 255);
}

# Adds a TCP listener on a free port to a QuickDB spec, and returns the port.
sub _tcp_spec {
    my ($set, $spec) = @_;
    my $port = free_port();
    if ($set->{family} eq 'PostgreSQL') {
        $spec->{port}   = $port;
        $spec->{config} = {listen_addresses => "'127.0.0.1'"};
    }
    else {
        # skip_grant_tables in the file is turned off so the restart in _tcp_login() checks logins.
        $spec->{config} = {mysqld => {skip_networking => '0', port => $port, 'bind-address' => '127.0.0.1', skip_grant_tables => '0'}};
    }
    return $port;
}

# Returns the DSN and login for a host-and-port connection to a started server.
sub _tcp_login {
    my ($db, $set, $port) = @_;

    return {dsn => "dbi:Pg:dbname=quickdb;host=127.0.0.1;port=$port", user => $db->username, pass => $db->password} if $set->{family} eq 'PostgreSQL';

    my $driver = ($set->{dbd} // $DBD{$set->{family}}) =~ s/^DBD:://r;
    # MySQL's own client library needs the server's key to log in with a password over plain TCP.
    my $key = $driver eq 'mysql' ? 'mysql_get_server_pubkey=1;' : '';
    my $dsn = "dbi:$driver:database=quickdb;${key}host=127.0.0.1;port=$port";
    return {dsn => $dsn, user => $db->username, pass => $db->password} if $set->{family} eq 'MariaDB';

    # MySQL and Percona turn networking off under --skip-grant-tables, which QuickDB always passes. Load the grant
    # tables, give root an empty password (so QuickDB's socket checks still log in), add a TCP user, and restart
    # without the flag.
    my $dbh = $db->connect;
    $dbh->do($_) for "FLUSH PRIVILEGES", "ALTER USER 'root'\@'localhost' IDENTIFIED BY ''", "CREATE USER 'qorm'\@'127.0.0.1' IDENTIFIED BY 'qorm'", "GRANT ALL ON *.* TO 'qorm'\@'127.0.0.1'";
    $dbh->disconnect;
    $db->stop;
    {
        no strict 'refs';
        no warnings 'redefine';
        my $class = ref($db);
        my $orig  = $class->can('start_command');
        *{"${class}::start_command"} = sub {
            grep { $_ ne '--skip-grant-tables' } $orig->(@_);
        };
    }
    $db->start;
    return {dsn => $dsn, user => 'qorm', pass => 'qorm'};
}

1;

__END__

=head1 ENVIRONMENT

=over 4

=item QORM_TEST_SETS

Comma-separated set names or families to run, such as
C<sqlite,postgresql-17> or C<MySQL>. Unset runs every set.

=item QORM_TEST_DBD_MYSQL

When true, every MySQL-family set runs through L<DBD::mysql> instead of
L<DBD::MariaDB>.

=item QORM_TEST_CONCURRENCY

The most database children one test file runs at once. Defaults to 4.

=item QDB_START_TIMEOUT

Seconds L<DBIx::QuickDB> waits for a server to start. Defaults to 60 here,
not QuickDB's 10.

=back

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
