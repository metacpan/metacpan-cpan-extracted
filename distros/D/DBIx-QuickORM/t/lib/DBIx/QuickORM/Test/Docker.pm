package DBIx::QuickORM::Test::Docker;
use strict;
use warnings;

use DBI;
use POSIX ();
use Carp qw/croak/;
use Time::HiRes qw/sleep time/;
use Test2::Tools::Basic qw/skip_all note/;

use Exporter qw/import/;
our @EXPORT = qw/docker_db/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Docker - Start one database server in docker for a dialect's test.

=head1 DESCRIPTION

The Oracle, SQL Server, Firebird, and Exasol dialects are tested against a
server in a docker container, one container per test file. C<docker_db()>
starts it on a free port of 127.0.0.1, waits until it answers a query, and
removes it when the test ends.

The test runs only when C<AUTHOR_TESTING> or C<TEST_QORM_DOCKER_DIALECTS> is
set. It skips when docker does not answer, the DBI driver does not load, a
client library it needs is missing, or the server does not come up.

=head1 SYNOPSIS

    use Test2::V0;
    use lib 't/lib';
    use DBIx::QuickORM::Test::Docker;

    my $db  = docker_db('oracle');    # skip_all unless it can run
    my $dbh = $db->connect;           # a new handle each call
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

=head1 EXPORTS

=over 4

=item $db = docker_db($name)

=item $db = docker_db($name, \%spec)

Starts the server for C<$name>: C<oracle>, C<sqlserver>, C<firebird>,
or C<exasol>. For another database, pass a hashref like the ones in this file.
Returns an object with two methods. C<connect()> returns a new handle with
C<RaiseError> and C<AutoCommit> on. C<name()> returns C<$name>. Calls
C<skip_all()> when the test cannot run. Each server starts with an empty
schema of its own.

=back

=head1 NOTES

=over 4

=item 1.

Set C<QORM_TEST_MSODBC> to the path of SQL Server's ODBC driver library, and
C<QORM_TEST_EXAODBC> to Exasol's. When a variable is not set, the library is
looked for under F<~/dbs> (see that directory's README on the development
machines). SQL Server's library is also looked for under F</opt/microsoft>.

=item 2.

Unless C<NLS_LANG> is already set, C<docker_db()> sets it to
C<AMERICAN_AMERICA.AL32UTF8>. Without it, DBD::Oracle mangles text that is
not ASCII. DBD::Oracle reads C<NLS_LANG> only on its first connect.

=item 3.

If an image is not present, docker pulls it first, which can take minutes.

=back

=cut

my $PASS = 'Qorm_Test_Pw1';

sub _odbc_lib {
    my ($var, @globs) = @_;
    return $ENV{$var} if $ENV{$var};
    my ($lib) = grep { -f } map { glob } @globs;
    return $lib;
}

my %SPEC = (
    oracle => {
        dbd   => 'DBD::Oracle',
        image => 'gvenzl/oracle-free:slim',
        port  => 1521,
        args  => ['-e', "ORACLE_PASSWORD=$PASS", '-e', 'APP_USER=qorm', '-e', "APP_USER_PASSWORD=$PASS"],
        env   => {NLS_LANG => 'AMERICAN_AMERICA.AL32UTF8'},
        dsn   => sub { ("dbi:Oracle://127.0.0.1:$_[0]/FREEPDB1", 'qorm', $PASS, {}) },
        probe => 'SELECT 1 FROM dual',
    },
    sqlserver => {
        dbd   => 'DBD::ODBC',
        lib   => sub { _odbc_lib('QORM_TEST_MSODBC', "$ENV{HOME}/dbs/msodbcsql-*/lib64/libmsodbcsql-*.so*", '/opt/microsoft/msodbcsql*/lib64/libmsodbcsql-*.so*') },
        image => 'mcr.microsoft.com/mssql/server:2025-latest',
        port  => 1433,
        args  => ['-e', 'ACCEPT_EULA=Y', '-e', 'MSSQL_PID=Developer', '-e', "MSSQL_SA_PASSWORD=$PASS"],
        dsn   => sub { ("dbi:ODBC:DRIVER={$_[1]};Server=127.0.0.1,$_[0];TrustServerCertificate=yes" . ($_[2] ? ';Database=qorm' : ''), 'sa', $PASS, {}) },
        probe => 'SELECT 1',
        init  => ['CREATE DATABASE qorm'],
    },
    firebird => {
        dbd   => 'DBD::Firebird',
        image => 'firebirdsql/firebird:5',
        port  => 3050,
        args  => ['-e', "FIREBIRD_ROOT_PASSWORD=$PASS", '-e', 'FIREBIRD_DATABASE=qorm.fdb', '-e', 'FIREBIRD_DATABASE_DEFAULT_CHARSET=UTF8'],
        dsn   => sub { ("dbi:Firebird:db=/var/lib/firebird/data/qorm.fdb;host=127.0.0.1;port=$_[0];ib_charset=UTF8", 'SYSDBA', $PASS, {ib_enable_utf8 => 1}) },
        probe => 'SELECT 1 FROM rdb$database',
    },
    exasol => {
        dbd   => 'DBD::ODBC',
        lib   => sub { _odbc_lib('QORM_TEST_EXAODBC', "$ENV{HOME}/dbs/exasol-odbc-*/lib/libexaodbc.so") },
        image => 'exasol/nano:2026.2.0-nano.9',
        port  => 8563,
        # Nano sizes its memory from the container's limit, and refuses to start without one.
        args  => ['--shm-size=512mb', '--pids-limit=-1', '--memory=4g'],
        dsn   => sub { ("dbi:ODBC:DRIVER={$_[1]};EXAHOST=127.0.0.1/nocertcheck:$_[0];CHARACTERDISPLAYSIZE=2" . ($_[2] ? ';EXASCHEMA=qorm' : ''), 'sys', 'exasol', {}) },
        probe => 'SELECT 1',
        init  => ['CREATE SCHEMA qorm'],
    },
);

my @CONTAINERS;

sub docker_db {
    my ($name, $spec) = @_;
    $spec //= $SPEC{$name} or croak "No docker database '$name'. Known: " . join(', ' => sort keys %SPEC);

    skip_all "Set AUTHOR_TESTING or TEST_QORM_DOCKER_DIALECTS to run the $name tests in docker"
        unless $ENV{AUTHOR_TESTING} || $ENV{TEST_QORM_DOCKER_DIALECTS};
    skip_all "$spec->{dbd} does not load: " . ($@ =~ s/\n.*//sr) unless eval "require $spec->{dbd}; 1";
    my $lib;
    if ($spec->{lib}) { $lib = $spec->{lib}->() or skip_all "The ODBC driver library for $name is not found" }
    skip_all "docker is not available" unless `docker info --format '{{.ServerVersion}}' 2>/dev/null` =~ m/\S/;

    $ENV{$_} //= $spec->{env}->{$_} for keys %{$spec->{env} // {}};

    # SQL Server 2025 sometimes crashes as it starts, more often when several start at once, so a server that stops
    # before it answers gets a new container, up to 10 tries. Three in a row crashed now and then.
    my ($self, $why);
    for my $try (1 .. 10) {
        ($self, $why) = _start($name, $spec, $lib);
        last if $self;
        note "Try $try: $why";
    }
    skip_all $why unless $self;

    if (my $init = $spec->{init}) {
        my $admin = $self->_dbh(0);
        $admin->do($_) for @$init;
        $admin->disconnect;
    }
    $self->{ready} = 1;
    return $self;
}

# Returns the started server, or undef and why it did not start.
sub _start {
    my ($name, $spec, $lib) = @_;

    my $container = "qorm-test-$name-$$-" . int(time * 1000);
    my @run       = ('docker', 'run', '-d', '--name', $container, '-p', "127.0.0.1::$spec->{port}", @{$spec->{args}}, $spec->{image});
    my $id        = _capture(@run);
    skip_all "docker could not start $spec->{image}" unless $id =~ m/\S/;
    push @CONTAINERS => $container;
    _trap_signals();

    my ($port) = _capture('docker', 'port', $container, "$spec->{port}/tcp") =~ m/:(\d+)\s*$/m;
    skip_all "docker gave $container no port" unless $port;

    my $self  = bless {name => $name, spec => $spec, port => $port, lib => $lib}, __PACKAGE__;
    my $wait  = $spec->{wait} // 300;
    my $start = time;
    my $said  = $start;
    my $err;
    until ($self->_answers($spec->{init} ? 0 : 1, \$err)) {
        my $state = _capture('docker', 'inspect', '-f', '{{.State.Status}} {{.State.ExitCode}} {{.State.OOMKilled}}', $container);
        unless ($state =~ m/^(?:running|created|restarting)\b/) {
            my $log = join(' | ', split(/\n/, _capture_all('docker', 'logs', '--tail', '5', $container)));
            _remove($container);
            return (undef, "The $name server in $container stopped (status, exit code, OOM killed: $state): $err. Last log lines: $log");
        }
        skip_all "The $name server did not answer within $wait seconds: $err" if time - $start > $wait;

        # A harness kills a test that prints nothing for a while, and a busy machine can take that long to start a server.
        if (time - $said >= 10) {
            $said = time;
            note sprintf("Waiting for the %s server, %d seconds so far", $name, $said - $start);
        }
        sleep 0.5;
    }

    return $self;
}

sub name { $_[0]->{name} }

sub connect { $_[0]->_dbh(1) }

sub _dbh {
    my $self = shift;
    my ($own) = @_;
    my ($dsn, $user, $pass, $attrs) = $self->{spec}->{dsn}->($self->{port}, $self->{lib}, $own);
    return DBI->connect($dsn, $user, $pass, {%$attrs, RaiseError => 1, PrintError => 0, AutoCommit => 1});
}

sub _answers {
    my $self = shift;
    my ($own, $err) = @_;
    my $ok = eval {
        my $dbh = $self->_dbh($own);
        $dbh->selectrow_array($self->{spec}->{probe});
        $dbh->disconnect;
        1;
    };
    $$err = $@ =~ s/\s+/ /gr unless $ok;
    return $ok;
}

# Runs a command and returns its output, with stderr as well.
sub _capture_all {
    my @cmd = @_;
    my $pid = open(my $fh, '-|') // return '';
    unless ($pid) {
        open(STDERR, '>&', \*STDOUT);
        exec(@cmd) or POSIX::_exit(127);    # no END blocks in the child
    }
    local $/;
    my $out = <$fh> // '';
    close($fh);
    return $out;
}

sub _capture {
    my @cmd = @_;
    open(my $fh, '-|', @cmd) or return '';
    local $/;
    my $out = <$fh> // '';
    close($fh);
    return $out;
}

my $PID = $$;

sub _cleanup {
    return unless $$ == $PID;
    _remove(shift @CONTAINERS) while @CONTAINERS;
}

sub _remove {
    my ($container) = @_;
    @CONTAINERS = grep { $_ ne $container } @CONTAINERS;
    _capture('docker', 'rm', '-f', $container) =~ m/\Q$container\E/ or warn "Could not remove the docker container $container\n";
}

# The handlers go in when the first container starts, so a test that skips keeps its own.
my $TRAPPED;

sub _trap_signals {
    return if $TRAPPED++;
    $SIG{$_} = sub { _cleanup(); exit 1 }
        for qw/INT TERM HUP/;
}

END { local $?; _cleanup() }

1;
