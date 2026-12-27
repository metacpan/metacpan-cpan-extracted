use strict;
use warnings;
use Test::More;

use Config;
use File::Temp qw(tempdir);
use RocksDB::XS;

# Needs several GB of memory, so it is not in t/
plan skip_all => 'Needs a 64-bit perl' if $Config{ptrsize} < 8;

# Fine on its own, too large as both key and value
my $large   = 'x' x (2**31);
my $dir     = tempdir(CLEANUP => 1);
my @options = (options => {create_if_missing => 1, merge_operator => 'stringappend'});
my $db      = RocksDB::XS->open("$dir/plain", @options);
my $batch   = RocksDB::XS::WriteBatch->new;
my $sst     = RocksDB::XS::SstFileWriter->new(@options[0, 1]);
$sst->open("$dir/large.sst");
my %objects = (database => $db, batch => $batch, 'SST file writer' => $sst);

for my $kind (qw(optimistic pessimistic)) {
  $objects{"$kind database"}    = RocksDB::XS->open("$dir/$kind", @options, transactions => $kind);
  $objects{"$kind transaction"} = $objects{"$kind database"}->begin_transaction;
}

for my $name (sort keys %objects) {
  for my $method (qw(put merge delete_range)) {
    next if $method eq 'delete_range' && $name =~ /optimistic|pessimistic/;
    eval { $objects{$name}->$method($large, $large) };
    like $@, qr/keys and values must together be smaller than 4 GB/, "$name: $method";
  }
}
is $batch->count, 0, 'nothing in the batch';
ok eval { $db->put('a', 1); 1 }, 'database still accepts writes' or diag $@;
undef $db;
delete $objects{database};
is(RocksDB::XS->open("$dir/plain", @options)->get('a'), 1, 'and can be opened again');

done_testing;
