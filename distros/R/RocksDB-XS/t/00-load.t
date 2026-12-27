use strict;
use warnings;
use Test::More;

use_ok 'RocksDB::XS';

like(RocksDB::XS->rocksdb_version, qr/^\d+\.\d+\.\d+$/, 'RocksDB version');
diag "RocksDB::XS $RocksDB::XS::VERSION, built against RocksDB " . RocksDB::XS->rocksdb_version . ", Perl $^V";

done_testing;
