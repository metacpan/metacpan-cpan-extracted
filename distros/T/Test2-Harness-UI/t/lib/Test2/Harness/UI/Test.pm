package Test2::Harness::UI::Test;
use strict;
use warnings;

use Test2::IPC qw/cull/;
use Test2::Tools::Basic qw/fail skip_all/;
use Test2::Tools::Subtest qw/subtest_buffered/;

use Importer Importer => 'import';
our @EXPORT    = qw/do_for_all_dbs/;
our @EXPORT_OK = qw/db_sets db_config/;

my $MAX_CHILDREN = 4;

my %FAMILY = (SQLite     => 'SQLite',     PostgreSQL => 'PostgreSQL', MariaDB => 'MariaDB',  MySQLCom => 'MySQL', Percona => 'MySQL');
my %ENGINE = (postgresql => 'PostgreSQL', mariadb    => 'MariaDB',    mysql   => 'MySQLCom', percona  => 'Percona');

sub do_for_all_dbs(&) {
    my ($code) = @_;

    my %running;
    for my $set (db_sets()) {
        _reap(\%running, $MAX_CHILDREN - 1);
        my $pid = fork // die "Could not fork: $!";
        _run_set($code, $set) unless $pid;
        $running{$pid} = $set->{name};
    }
    _reap(\%running, 0);

    return;
}

sub db_sets {
    my @sets = map { {name => lc($_), driver => $_, family => $FAMILY{$_}, bin => undef} } sort keys %FAMILY;

    for my $bin ($ENV{HOME} ? glob("$ENV{HOME}/dbs/*/bin") : ()) {
        my ($name, $engine) = $bin =~ m{/(([a-z]+)-[\d.]+)/bin$} or next;
        my $driver = $ENGINE{$engine} or next;
        next if $name =~ m/^postgresql-9\./;    # the schema needs identity columns, PostgreSQL 10+
        push @sets => {name => $name, driver => $driver, family => $FAMILY{$driver}, bin => $bin};
    }

    my %want = map { lc($_) => 1 } split m/\s*,\s*/, $ENV{YATH_UI_TEST_SETS} // '';
    return @sets unless %want;
    return grep { $want{lc $_->{name}} || $want{lc $_->{family}} } @sets;
}

sub db_config {
    my ($db, %params) = @_;
    require Test2::Harness::UI::Config;
    return Test2::Harness::UI::Config->new(
        dbi_dsn  => $db->connect_string('quickdb'),
        dbi_user => $db->username // '',
        dbi_pass => $db->password // '',
        %params,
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
    my ($code, $set) = @_;

    # Children inherit the parent's random seed, and temporary names would collide.
    srand();

    # QuickDB finds its server programs when it loads, so the install's bin must be earlier in the $PATH by then.
    $ENV{PATH} = "$set->{bin}:$ENV{PATH}" if $set->{bin};

    my %spec = (driver => $set->{driver}, fast_destroy => 1);
    $spec{dbd_driver} = 'DBD::MariaDB' if $set->{family} =~ m/^(?:MariaDB|MySQL)$/;

    my $ok = eval {
        require Test2::Tools::QuickDB;
        subtest_buffered $set->{name} => sub {
            # QuickDB's viable() ignores the dbd_driver asked for and checks DBD::mysql alone. Drop this once a
            # DBIx::QuickDB release has the dbd-interchange fix.
            skip_all "DBD::MariaDB is not installed" if $spec{dbd_driver} && !eval { require DBD::MariaDB; 1 };
            my $db = Test2::Tools::QuickDB::get_db_or_skipall(\%spec);
            skip_all "This PostgreSQL install has no citext extension" if $set->{family} eq 'PostgreSQL' && !$db->connect->selectrow_array(q{SELECT 1 FROM pg_available_extensions WHERE name = 'citext'});
            $code->($db, {%$set});
        };
        1;
    };
    warn $@ unless $ok;
    exit($ok ? 0 : 255);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Test - Run a test block against every available database.

=head1 DESCRIPTION

Runs a block once per database set, each in its own child process and
buffered subtest, at most four at once. The sets are SQLite (a temporary
file), the PostgreSQL, MySQL, Percona, and MariaDB servers on C<$PATH>, and
every install under F<~/dbs/E<lt>engineE<gt>-E<lt>versionE<gt>/bin>. A set
that cannot run here is skipped. MySQL-family sets connect through
L<DBD::MariaDB>.

Test files must not load L<DBIx::QuickDB> themselves: it finds its server
programs when it loads, and each set puts its own first in C<$PATH>.

=head1 SYNOPSIS

    use Test2::V0;
    use lib 't/lib';
    use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

    do_for_all_dbs {
        my ($db, $set) = @_;
        my $config = db_config($db);
        ok($config->orm, "connected to $set->{name}");
    };

    done_testing;

=head1 EXPORTS

=over 4

=item do_for_all_dbs { my ($db, $set) = @_; ... }

Runs the block for every set, with a started L<DBIx::QuickDB> database and
the set as a hashref of C<name>, C<driver>, C<family> (C<SQLite>,
C<PostgreSQL>, C<MySQL>, or C<MariaDB>), and C<bin>.

=item @sets = db_sets()

Returns the sets C<do_for_all_dbs()> runs.

=item $config = db_config($db, %params)

Returns a L<Test2::Harness::UI::Config> for the database's C<quickdb>
database, with any other C<new()> arguments given.

=back

=head1 ENVIRONMENT

=over 4

=item YATH_UI_TEST_SETS

Comma-separated set names or families to run, such as C<sqlite,postgresql-17>
or C<MySQL>. When it is unset, every set runs.

=back

=cut
