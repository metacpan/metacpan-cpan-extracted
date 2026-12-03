package CHTest;
# Shared helpers for the DBD::ClickHouse test suite.
#
# Live tests run only when DBD_CLICKHOUSE_TEST_DSN is set, e.g.
#   DBD_CLICKHOUSE_TEST_DSN='dbi:ClickHouse:database=default;host=localhost'
# Credentials: DBD_CLICKHOUSE_TEST_USER / DBD_CLICKHOUSE_TEST_PASSWORD
# (DBD_CLICKHOUSE_TEST_PASS is accepted as an alias), or
# DBD_CLICKHOUSE_TEST_CLIENT_CONFIG=1 to read ~/.clickhouse-client/config.xml.
# Credentials are never printed.
#
# Scratch tables are named <db>.<prefix>_<pid>_<time>_<n> and are dropped
# in END and on INT/TERM. The database is DBD_CLICKHOUSE_TEST_DB, else the
# DSN database= key, else "default". The prefix is
# DBD_CLICKHOUSE_TEST_PREFIX (default DBD_CH_Test). Any DDL/DML helper
# refuses other table names.
use strict;
use warnings;
use Exporter 'import';
use Test::More ();
our @EXPORT_OK = qw(live_dbh scratch_table drop_scratch guard_table creds);

my @SCRATCH;   # list of qualified table names
my $N = 0;

sub creds {
    my ($u, $p) = ($ENV{DBD_CLICKHOUSE_TEST_USER}, $ENV{DBD_CLICKHOUSE_TEST_PASSWORD} // $ENV{DBD_CLICKHOUSE_TEST_PASS});
    if ($ENV{DBD_CLICKHOUSE_TEST_CLIENT_CONFIG} && (!defined $u || !defined $p)) {
        my $f = "$ENV{HOME}/.clickhouse-client/config.xml";
        if (open my $fh, '<', $f) {
            local $/;
            my $x = <$fh>;
            ($u) = $x =~ m{<user>([^<]*)</user>} if !defined $u;
            ($p) = $x =~ m{<password>([^<]*)</password>} if !defined $p;
            for ($u, $p) { next if !defined; s/&lt;/</g; s/&gt;/>/g; s/&quot;/"/g; s/&apos;/'/g; s/&amp;/&/g; }
        }
    }
    return ($u // '', $p // '');
}

sub live_dbh {
    my (%attr) = @_;
    my $dsn = $ENV{DBD_CLICKHOUSE_TEST_DSN};
    if (!$dsn) {
        Test::More::plan(skip_all => 'set DBD_CLICKHOUSE_TEST_DSN to run live tests');
        exit 0;
    }
    require DBI;
    my ($u, $p) = creds();
    return DBI->connect($dsn, $u, $p, { RaiseError => 1, PrintError => 0, %attr });
}

sub _prefix {
    my $p = $ENV{DBD_CLICKHOUSE_TEST_PREFIX};
    $p = 'DBD_CH_Test' if !defined $p || $p eq '';
    die "DBD_CLICKHOUSE_TEST_PREFIX must be a simple identifier\n"
        unless $p =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    return $p;
}

sub _db {
    return $ENV{DBD_CLICKHOUSE_TEST_DB} if defined $ENV{DBD_CLICKHOUSE_TEST_DB} && $ENV{DBD_CLICKHOUSE_TEST_DB} ne '';
    my $dsn = $ENV{DBD_CLICKHOUSE_TEST_DSN} || '';
    return $1 if $dsn =~ /database=([^;]+)/;
    return 'default';
}

sub guard_table {
    my ($name) = @_;
    my $db = _db();
    my $prefix = _prefix();
    die "refusing to touch $name: not a $db.$prefix scratch table\n"
        unless $name =~ /\A\Q$db\E\.\Q$prefix\E_\d+_\d+_\d+\z/;
    return $name;
}

sub scratch_table {
    my ($dbh, $columns, $engine) = @_;
    my $name = guard_table(sprintf('%s.%s_%d_%d_%d', _db(), _prefix(), $$, time, ++$N));
    $engine ||= 'MergeTree ORDER BY tuple()';
    $dbh->do("CREATE TABLE $name ($columns) ENGINE = $engine");
    push @SCRATCH, $name;
    return $name;
}

sub drop_scratch {
    return unless @SCRATCH;
    my $dbh = eval { live_dbh(RaiseError => 0, PrintError => 0) };
    while (my $name = pop @SCRATCH) {
        guard_table($name);
        if ($dbh) {
            eval { $dbh->do("DROP TABLE IF EXISTS $name") };
        }
    }
}

$SIG{INT} = $SIG{TERM} = sub { drop_scratch(); exit 1 };
END { drop_scratch() }

1;
