package RocksDB::XS::BackupEngine;
use strict;
use warnings;

use Carp ();

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

sub open {
  my ($class, $dir) = @_;
  Carp::croak('RocksDB::XS::BackupEngine: directory is required') unless defined $dir && length $dir;
  return bless $class->_open($dir), ref $class || $class;
}

sub create_new_backup {
  my ($self, $db, %args) = @_;
  RocksDB::XS::_known_args('create_new_backup option', \%args, 'flush_before_backup');
  $self->_create_new_backup($db, $args{flush_before_backup} ? 1 : 0);
}

sub purge_old_backups {
  my ($self, $keep) = @_;
  $self->_purge_old_backups(_number(keep => $keep));    # undef would otherwise mean 0 and delete every backup
}

sub restore {
  my ($self, $id, $db_dir, %args) = @_;
  RocksDB::XS::_known_args('restore option', \%args, qw(keep_log_files wal_dir));
  $self->_restore(_number('backup id' => $id), $db_dir, $args{wal_dir} // $db_dir, $args{keep_log_files} ? 1 : 0);
}

sub restore_latest {
  my ($self, $db_dir, %args) = @_;
  RocksDB::XS::_known_args('restore_latest option', \%args, qw(keep_log_files wal_dir));
  $self->_restore(undef, $db_dir, $args{wal_dir} // $db_dir, $args{keep_log_files} ? 1 : 0);
}

sub verify_backup {
  my ($self, $id) = @_;
  $self->_verify_backup(_number('backup id' => $id));
}

# RocksDB takes these as uint32_t
sub _number {
  my ($what, $value) = @_;
  Carp::croak("RocksDB::XS::BackupEngine: $what must be a non-negative integer")
    unless defined $value && $value =~ /^\d+\z/a && $value <= 4294967295;
  return $value;
}

1;

=encoding utf8

=head1 NAME

RocksDB::XS::BackupEngine - Incremental RocksDB backups

=head1 SYNOPSIS

  my $backups = RocksDB::XS::BackupEngine->open('/backups/mydb');
  $backups->create_new_backup($db, flush_before_backup => 1);
  $backups->purge_old_backups(7);

  for my $backup (@{$backups->backup_info}) {
    say "$backup->{id}: $backup->{size} bytes at " . localtime $backup->{timestamp};
  }

  $backups->restore_latest('/var/lib/mydb');

=head1 DESCRIPTION

Backups share unchanged files with earlier backups, so they are cheap to make often. Restore into a directory where
the database is not open. See L<How to backup RocksDB|https://github.com/facebook/rocksdb/wiki/How-to-backup-RocksDB>.

=head1 METHODS

=head2 open

  my $backups = RocksDB::XS::BackupEngine->open($dir);

=head2 create_new_backup

  $backups->create_new_backup($db);
  $backups->create_new_backup($db, flush_before_backup => 1);

Not supported for read-only and secondary instances, their backups would lack all data the writer has not flushed yet.

=head2 backup_info

  my $info = $backups->backup_info;    # [{id => 1, timestamp => ..., size => ..., number_files => ...}, ...]

=head2 verify_backup

  $backups->verify_backup($id);

Checks that all files of the backup exist and have the right size, but not their contents. To check those too, restore
the backup into a temporary directory, which compares checksums.

=head2 purge_old_backups

  $backups->purge_old_backups($keep);

Deletes all but the newest C<$keep> backups.

=head2 restore

  $backups->restore($id, $db_dir);
  $backups->restore($id, $db_dir, wal_dir => $wal_dir, keep_log_files => 1);

=head2 restore_latest

  $backups->restore_latest($db_dir);

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
