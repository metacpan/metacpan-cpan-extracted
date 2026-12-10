use Test2::V0;

# Each MySQL-family driver puts the DBD named by its environment variables ahead
# of the default order. No server is needed.

use DBIx::QuickDB::Driver::MariaDB;
use DBIx::QuickDB::Driver::MySQLCom;
use DBIx::QuickDB::Driver::Percona;

my @DEFAULT = ('DBD::MariaDB', 'DBD::mysql');

{
    local @ENV{qw/QDB_MARIADB_DBD QDB_MYSQLD_DBD QDB_PERCONA_DBD/};

    is([DBIx::QuickDB::Driver::MariaDB->dbd_driver_order],  \@DEFAULT, "MariaDB default order");
    is([DBIx::QuickDB::Driver::MySQLCom->dbd_driver_order], \@DEFAULT, "MySQLCom default order");
    is([DBIx::QuickDB::Driver::Percona->dbd_driver_order],  \@DEFAULT, "Percona default order");
}

{
    local $ENV{QDB_MARIADB_DBD} = 'MARIADB';
    local $ENV{QDB_MYSQLD_DBD}  = 'MYSQLD';
    local $ENV{QDB_PERCONA_DBD} = 'PERCONA';

    is([DBIx::QuickDB::Driver::MariaDB->dbd_driver_order],  ['MARIADB', 'MYSQLD', @DEFAULT], "MariaDB reads its own variable, then QDB_MYSQLD_DBD");
    is([DBIx::QuickDB::Driver::MySQLCom->dbd_driver_order], ['MYSQLD', @DEFAULT],            "MySQLCom reads QDB_MYSQLD_DBD");
    is([DBIx::QuickDB::Driver::Percona->dbd_driver_order],  ['PERCONA', 'MYSQLD', @DEFAULT], "Percona reads its own variable, then QDB_MYSQLD_DBD");
}

done_testing;
