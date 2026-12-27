use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put('version', 1);

my $backups = RocksDB::XS::BackupEngine->open("$dir/backups");
$backups->create_new_backup($db);
$db->put('version', 2);
$backups->create_new_backup($db, flush_before_backup => 1);
$db->put('version', 3);

my $info = $backups->backup_info;
is scalar @$info, 2, 'two backups';
is_deeply [sort keys %{$info->[0]}], [qw(id number_files size timestamp)], 'info fields';
my ($first, $second) = map { $_->{id} } @$info;
ok $info->[1]{timestamp} >= time - 60, 'recent timestamp';
$backups->verify_backup($_) for $first, $second;
pass 'backups verify';

$backups->restore_latest("$dir/latest");
is(RocksDB::XS->open("$dir/latest")->get('version'), 2, 'restored latest');
$backups->restore($first, "$dir/first", wal_dir => "$dir/first", keep_log_files => 0);
is(RocksDB::XS->open("$dir/first")->get('version'), 1, 'restored a specific backup');

for my $keep (undef, 'x', '1.5', -1, 2**32) {
  eval { $backups->purge_old_backups($keep) };
  like $@, qr/keep must be a non-negative integer/, 'invalid keep (' . ($keep // 'undef') . ')';
}
eval { $backups->purge_old_backups("\x{663}") };
like $@, qr/keep must be a non-negative integer/, 'invalid keep (non-ASCII digit)';
is scalar @{$backups->backup_info}, 2, 'invalid keep deletes nothing';
eval { $backups->verify_backup(2**32 + $first) };
like $@, qr/backup id must be a non-negative integer/, 'backup id too large';
$backups->purge_old_backups(1);
is_deeply [map { $_->{id} } @{$backups->backup_info}], [$second], 'purged old backups';

eval { $backups->verify_backup($first) };
isa_ok $@, 'RocksDB::XS::Error', 'purged backup';
eval { $backups->restore(9999, "$dir/nope") };
isa_ok $@, 'RocksDB::XS::Error', 'unknown backup';
eval { $backups->restore(undef, "$dir/nope") };
like $@, qr/backup id must be a non-negative integer/, 'missing id';
for my $case (
  [create_new_backup => $db, flush => 1],
  [restore        => $second,     "$dir/typo", waldir => "$dir/wal"],
  [restore_latest => "$dir/typo", waldir => "$dir/wal"]
  )
{
  my ($method, @args) = @$case;
  eval { $backups->$method(@args) };
  like $@, qr/unknown $method option '(?:flush|waldir)' at \Q${\__FILE__}\E line/, "$method with unknown option";
}
ok !-e "$dir/typo", 'nothing was restored';
is scalar @{$backups->backup_info}, 1, 'no backup was made';
eval { RocksDB::XS::BackupEngine->open('') };
like $@, qr/directory is required/, 'missing directory';

$db->close;
eval { $backups->create_new_backup($db) };
like $@, qr/database is closed/, 'closed database';

done_testing;
