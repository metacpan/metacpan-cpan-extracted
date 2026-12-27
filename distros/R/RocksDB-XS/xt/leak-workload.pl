#!/usr/bin/env perl
# Repeats the most common operations, including error paths, for native memory checkers. Used by CI with valgrind:
#
#   PERL_DESTRUCT_LEVEL=2 valgrind --leak-check=full --errors-for-leak-kinds=definite --error-exitcode=1 \
#     perl -Mblib xt/leak-workload.pl
#
# And on macOS with leaks, which needs a debuggable copy of perl:
#
#   cp "$(perl -MConfig -e 'print $Config{perlpath}')" /tmp/perl-debug
#   codesign -s - -f --entitlements xt/get-task-allow.plist /tmp/perl-debug
#   leaks --atExit -- /tmp/perl-debug -Mblib xt/leak-workload.pl
use strict;
use warnings;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $rounds = shift // 3;
my $dir    = tempdir(CLEANUP => 1);

my $nomerge = RocksDB::XS->open("$dir/nomerge", options => {create_if_missing => 1});
for my $round (1 .. $rounds) {
  my $db = RocksDB::XS->open(
    "$dir/db",
    options         => {create_if_missing => 1, create_missing_column_families => 1, merge_operator => 'uint64add'},
    column_families => {cf                => undef},
    statistics      => 1
  );
  my $cf    = $db->column_family('cf');
  my $plain = $nomerge->create_column_family("plain$round");
  for my $i (1 .. 500) {
    $db->put("k$i", "v$i");
    $db->get("k$i");
    $db->get('missing');
    $cf->put("k$i", 1);
    $db->multi_get(["k$i", 'nope']);
    $db->merge('n', pack('Q<', 1));
    $db->key_may_exist("k$i");
    my $batch = RocksDB::XS::WriteBatch->new;
    $batch->put("b$i", 1);
    $batch->delete("b$i", {column_family => $cf});
    $db->write($batch, {sync => 0});
    $batch->clear;
    eval { $batch->merge('n', 1, {column_family => $plain}) };
    $batch->put("b$i", 1, {column_family => $plain});
    my $copy = RocksDB::XS::WriteBatch->new_from_data($batch->data);
    my $snap = $db->snapshot;
    my $it   = $db->iterator({snapshot => $snap, iterate_upper_bound => 'k5', iterate_lower_bound => 'k1'});
    $it->seek_to_first;
    $it->key;
    $it->value;
    $it->next if $it->valid;
    eval { $db->put('k', 'v', {bogus => 1}) };
    eval { RocksDB::XS->open("$dir/missing") };
    eval { $db->get(undef) };
    eval { RocksDB::XS::WriteBatch->new_from_data('x') };
    eval { RocksDB::XS::WriteBatch->new_from_data("\x{263a}") };
  }
  $db->property('rocksdb.stats');
  $db->property_int('rocksdb.estimate-num-keys');
  $db->statistics;
  $db->approximate_sizes([['a', 'z']]);
  $db->flush;
  $db->compact_range;
  $db->checkpoint("$dir/checkpoint$round");
  eval { $db->checkpoint("$dir/checkpoint$round") };

  my $backups = RocksDB::XS::BackupEngine->open("$dir/backups");
  $backups->create_new_backup($db);
  $backups->backup_info;
  $backups->purge_old_backups(1);
  eval { $backups->restore(9999, "$dir/nope") };

  my $sst = RocksDB::XS::SstFileWriter->new(options => {merge_operator => 'uint64add'});
  $sst->open("$dir/f$round.sst");
  $sst->put(sprintf('s%03d', $_), 1) for 1 .. 100;
  eval { $sst->put('a', 1) };
  $sst->finish;
  $db->ingest(["$dir/f$round.sst"]);

  my $tmp = $db->create_column_family("tmp$round");
  $db->drop_column_family($tmp);
  RocksDB::XS->list_column_families("$dir/db");
}

for my $kind (qw(optimistic pessimistic)) {
  my $db = RocksDB::XS->open("$dir/$kind", options => {create_if_missing => 1}, transactions => $kind);
  for my $i (1 .. 300) {
    my $txn = $db->begin_transaction({set_snapshot => 1});
    $txn->put("k$i", 1);
    $txn->get("k$i");
    $txn->get_for_update("k$i");
    my $it = $txn->iterator;
    $it->seek_to_first;
    undef $it;
    $txn->set_savepoint;
    $txn->delete("k$i");
    $txn->rollback_to_savepoint;
    eval { $txn->rollback_to_savepoint };
    $i % 2 ? $txn->commit : $txn->rollback;
    my $abandoned = $db->begin_transaction;
    $abandoned->put('x', 1);
  }
}

print "done\n";
