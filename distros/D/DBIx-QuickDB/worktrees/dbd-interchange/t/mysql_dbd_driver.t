use FindBin qw/$Bin/;
use lib "$Bin/lib";
use QDB::Installs qw/run_per_install/;    # before Test2::V0: it loads Test2::IPC
use Test2::V0;

# The MySQL-family drivers use the DBD asked for through dbd_driver, in viable()
# as well as in the connection, and never fall back to the other one.
#
# The parent process must not load DBIx::QuickDB; each install's body runs in
# an isolated child that sets $PATH first. See t/lib/QDB/Installs.pm.

my $SPEC = {driver => 'MySQL', bootstrap => 1, autostart => 1, load_sql => 1};

# The driver for the server this install provides. 'MySQL' alone would prefer a
# MariaDB server found later in $PATH.
sub install_driver {
    my ($inst) = @_;

    for my $driver (qw/MariaDB MySQLCom Percona/) {
        my $class = "DBIx::QuickDB::Driver::$driver";
        eval "require $class; 1"     or die $@;
        my $bin = $class->server_bin or next;
        return $driver if !$inst->{bin_dir} || index($bin, "$inst->{bin_dir}/") == 0;
    }

    die "No MySQL-family driver found for install '$inst->{name}'\n";
}

sub check_db {
    my ($driver, $dbd, $dsn) = @_;

    my $db = DBIx::QuickDB->build_db({driver => $driver, dbd_driver => $dbd});
    is($db->dbd_driver, $dbd, "instance uses $dbd");
    like($db->connect_string, qr/^dbi:$dsn:dbname=quickdb;\Q${\lc($dsn)}\E_socket=/, "connect string is for $dbd");

    my $dbh = $db->connect;
    is($dbh->{Driver}->{Name},            $dsn, "connected through $dbd");
    is($dbh->selectrow_array('SELECT 1'), 1,    "query through $dbd");
}

run_per_install(
    MySQL => sub {
        my ($inst) = @_;

        # Without DBD::mysql, as on a host with only DBD::MariaDB installed.
        # The parent may have loaded it already, so forget that as well.
        my $loaded = delete $INC{'DBD/mysql.pm'};
        my $hide   = sub { die "DBD::mysql is hidden by the test\n" if $_[1] eq 'DBD/mysql.pm'; return };
        unshift @INC => $hide;

        require DBIx::QuickDB;
        require DBIx::QuickDB::Driver::MySQL;
        my $class  = 'DBIx::QuickDB::Driver::MySQL';
        my $driver = install_driver($inst);
        note "Using the $driver driver";

        subtest only_mariadb => sub {
            skip_all "DBD::MariaDB is not installed" unless eval { require DBD::MariaDB; 1 };

            my ($ok, $why) = $class->viable({%$SPEC, dbd_driver => 'DBD::mysql'});
            ok(!$ok, "not viable when asked for DBD::mysql and it cannot be loaded");
            like($why, qr/Could not load 'DBD::mysql'/, "reason names the requested DBD");

            ($ok, $why) = $class->viable({%$SPEC, dbd_driver => 'DBD::MariaDB'});
            ok($ok, "viable when asked for DBD::MariaDB") or diag $why;

            is($class->choose({dbd_driver => 'DBD::mysql'}), undef, "choose() finds nothing for DBD::mysql");

            check_db($driver, 'DBD::MariaDB', 'MariaDB');
        };

        @INC = grep { !ref($_) || $_ != $hide } @INC;
        $INC{'DBD/mysql.pm'} = $loaded if $loaded;

        subtest dbd_mysql => sub {
            skip_all "DBD::mysql is not installed" unless eval { require DBD::mysql; 1 };
            check_db($driver, 'DBD::mysql', 'mysql');
        };

        subtest unsupported => sub {
            my ($ok, $why) = $class->viable({%$SPEC, dbd_driver => 'DBD::SQLite'});
            ok(!$ok, "not viable when asked for a DBD that is not for MySQL");
            like($why, qr/dbd_driver 'DBD::SQLite' is not supported/, "reason names the unsupported DBD");

            like(
                dies { DBIx::QuickDB::Driver::MySQL->new(dbd_driver => 'DBD::SQLite') },
                qr/dbd_driver 'DBD::SQLite' is not supported/,
                "the generic driver's new() names the unsupported DBD",
            );

            like(
                dies { DBIx::QuickDB::Driver::MySQL->version_string({dbd_driver => 'DBD::SQLite'}) },
                qr/dbd_driver 'DBD::SQLite' is not supported/,
                "the generic driver's version_string() names the unsupported DBD",
            );
        };
    }
);

done_testing;
