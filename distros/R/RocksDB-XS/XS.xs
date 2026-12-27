/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
 * version 2.0. */

/* Thin shim: every XSUB forwards to rocksdbxs.c. Argument handling that is not on a hot path lives in the Perl
 * modules under lib/. */

#define PERL_NO_GET_CONTEXT
#include "rocksdbxs.h"

#include "XSUB.h"

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS

PROTOTYPES: DISABLE

BOOT:
  rdbx_boot(aTHX);

const char *
rocksdb_version(...)
  CODE:
    RETVAL = RDBX_ROCKSDB_VERSION;
  OUTPUT:
    RETVAL

void
_test_throw(const char *message)
  CODE:
    rdbx_throw_msg(aTHX_ message);

int
_names_option(const char *optstr, const char *name)
  CODE:
    RETVAL = rdbx_names_option(optstr, name);
  OUTPUT:
    RETVAL

SV *
_open(const char *path, int kind, int mode, SV *secondary, int ttl, const char *dbopts, AV *cfnames, AV *cfopts, int statistics, SV *txnopts)
  CODE:
    RETVAL = rdbx_open(aTHX_ path, kind, mode, SvOK(secondary) ? rdbx_str(aTHX_ secondary, "secondary") : NULL, ttl, dbopts, cfnames,
                       cfopts, statistics, SvROK(txnopts) && SvTYPE(SvRV(txnopts)) == SVt_PVAV ? (AV *)SvRV(txnopts) : NULL);
  OUTPUT:
    RETVAL

SV *
_list_column_families(const char *path, const char *opts)
  CODE:
    RETVAL = rdbx_list_column_families(aTHX_ path, opts);
  OUTPUT:
    RETVAL

void
_destroy(const char *path, const char *opts)
  CODE:
    rdbx_destroy_db(aTHX_ path, opts);

void
_repair(const char *path, const char *opts)
  CODE:
    rdbx_repair_db(aTHX_ path, opts);

void
close(rdbx_handle *self)
  CODE:
    rdbx_close(aTHX_ self);

int
is_closed(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_is_closed(aTHX_ self);
  OUTPUT:
    RETVAL

SV *
get(rdbx_handle *self, SV *key, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_get(aTHX_ self, key, opts);
  OUTPUT:
    RETVAL

void
put(rdbx_handle *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_write_op(aTHX_ self, RDBX_OP_PUT, key, value, opts);

void
delete(rdbx_handle *self, SV *key, SV *opts = NULL)
  CODE:
    rdbx_write_op(aTHX_ self, RDBX_OP_DELETE, key, NULL, opts);

void
single_delete(rdbx_handle *self, SV *key, SV *opts = NULL)
  CODE:
    rdbx_write_op(aTHX_ self, RDBX_OP_SINGLE_DELETE, key, NULL, opts);

void
delete_range(rdbx_handle *self, SV *start, SV *limit, SV *opts = NULL)
  CODE:
    rdbx_delete_range(aTHX_ self, start, limit, opts);

void
merge(rdbx_handle *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_write_op(aTHX_ self, RDBX_OP_MERGE, key, value, opts);

SV *
multi_get(rdbx_handle *self, SV *keys, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_multi_get(aTHX_ self, keys, opts);
  OUTPUT:
    RETVAL

int
key_may_exist(rdbx_handle *self, SV *key, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_key_may_exist(aTHX_ self, key, opts);
  OUTPUT:
    RETVAL

SV *
iterator(rdbx_handle *self, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_iterator(aTHX_ self, opts);
  OUTPUT:
    RETVAL

SV *
approximate_sizes(rdbx_handle *self, SV *ranges)
  CODE:
    RETVAL = rdbx_approximate_sizes(aTHX_ self, ranges);
  OUTPUT:
    RETVAL

void
flush(rdbx_handle *self, SV *opts = NULL)
  CODE:
    rdbx_flush(aTHX_ self, opts);

void
compact_range(rdbx_handle *self, SV *start = NULL, SV *limit = NULL)
  CODE:
    rdbx_compact_range(aTHX_ self, start, limit);

SV *
property(rdbx_handle *self, const char *name)
  CODE:
    RETVAL = rdbx_property(aTHX_ self, name);
  OUTPUT:
    RETVAL

SV *
property_int(rdbx_handle *self, const char *name)
  CODE:
    RETVAL = rdbx_property_int(aTHX_ self, name);
  OUTPUT:
    RETVAL

void
ingest(rdbx_handle *self, SV *files, SV *opts = NULL)
  CODE:
    rdbx_ingest(aTHX_ self, files, opts);

SV *
name(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_cf_name(aTHX_ self);
  OUTPUT:
    RETVAL

void
write(rdbx_handle *self, rdbx_batch *batch, SV *opts = NULL)
  CODE:
    rdbx_write(aTHX_ self, batch, opts);

SV *
snapshot(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_snapshot(aTHX_ self);
  OUTPUT:
    RETVAL

void
flush_wal(rdbx_handle *self, SV *sync = NULL)
  CODE:
    rdbx_flush_wal(aTHX_ self, sync);

SV *
statistics(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_statistics(aTHX_ self);
  OUTPUT:
    RETVAL

SV *
latest_sequence_number(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_latest_sequence_number(aTHX_ self);
  OUTPUT:
    RETVAL

SV *
column_family(rdbx_handle *self, SV *name)
  CODE:
    RETVAL = rdbx_column_family(aTHX_ self, rdbx_name(aTHX_ name, "column family name")); /* bytes, like keys and the names given to open */
  OUTPUT:
    RETVAL

SV *
_create_column_family(rdbx_handle *self, SV *name, const char *opts)
  CODE:
    RETVAL = rdbx_create_column_family(aTHX_ self, rdbx_name(aTHX_ name, "column family name"), opts);
  OUTPUT:
    RETVAL

void
drop_column_family(rdbx_handle *self, rdbx_handle *cf)
  CODE:
    rdbx_drop_column_family(aTHX_ self, cf);

SV *
_column_families(rdbx_handle *self)
  CODE:
    RETVAL = rdbx_column_families(aTHX_ self);
  OUTPUT:
    RETVAL

void
try_catch_up_with_primary(rdbx_handle *self)
  CODE:
    rdbx_try_catch_up_with_primary(aTHX_ self);

void
_checkpoint(rdbx_handle *self, const char *dir, SV *log_size_for_flush)
  CODE:
    rdbx_checkpoint(aTHX_ self, dir, log_size_for_flush);

SV *
begin_transaction(rdbx_handle *self, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_begin_transaction(aTHX_ self, opts);
  OUTPUT:
    RETVAL

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::WriteBatch

SV *
_new(SV *class, SV *data = NULL)
  CODE:
    PERL_UNUSED_VAR(class);
    RETVAL = rdbx_batch_new(aTHX_ data);
  OUTPUT:
    RETVAL

void
put(rdbx_batch *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_batch_op(aTHX_ self, RDBX_OP_PUT, key, value, opts);

void
merge(rdbx_batch *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_batch_op(aTHX_ self, RDBX_OP_MERGE, key, value, opts);

void
delete(rdbx_batch *self, SV *key, SV *opts = NULL)
  CODE:
    rdbx_batch_op(aTHX_ self, RDBX_OP_DELETE, key, NULL, opts);

void
single_delete(rdbx_batch *self, SV *key, SV *opts = NULL)
  CODE:
    rdbx_batch_op(aTHX_ self, RDBX_OP_SINGLE_DELETE, key, NULL, opts);

void
delete_range(rdbx_batch *self, SV *start, SV *limit, SV *opts = NULL)
  CODE:
    rdbx_batch_op(aTHX_ self, RDBX_OP_DELETE_RANGE, start, limit, opts);

int
count(rdbx_batch *self)
  CODE:
    RETVAL = rdbx_batch_count(aTHX_ self);
  OUTPUT:
    RETVAL

void
clear(rdbx_batch *self)
  CODE:
    rdbx_batch_clear(aTHX_ self);

SV *
data(rdbx_batch *self)
  CODE:
    RETVAL = rdbx_batch_data(aTHX_ self);
  OUTPUT:
    RETVAL

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::Iterator

int
valid(rdbx_iter *self)
  CODE:
    RETVAL = rdbx_iter_valid(aTHX_ self);
  OUTPUT:
    RETVAL

void
seek(rdbx_iter *self, SV *key)
  CODE:
    rdbx_iter_seek(aTHX_ self, key);

void
seek_for_prev(rdbx_iter *self, SV *key)
  CODE:
    rdbx_iter_seek_for_prev(aTHX_ self, key);

void
seek_to_first(rdbx_iter *self)
  CODE:
    rdbx_iter_seek_to_first(aTHX_ self);

void
seek_to_last(rdbx_iter *self)
  CODE:
    rdbx_iter_seek_to_last(aTHX_ self);

void
next(rdbx_iter *self)
  CODE:
    rdbx_iter_next(aTHX_ self);

void
prev(rdbx_iter *self)
  CODE:
    rdbx_iter_prev(aTHX_ self);

SV *
key(rdbx_iter *self)
  CODE:
    RETVAL = rdbx_iter_key(aTHX_ self);
  OUTPUT:
    RETVAL

SV *
value(rdbx_iter *self)
  CODE:
    RETVAL = rdbx_iter_value(aTHX_ self);
  OUTPUT:
    RETVAL

void
refresh(rdbx_iter *self)
  CODE:
    rdbx_iter_refresh(aTHX_ self);

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::Snapshot

void
release(rdbx_snap *self)
  CODE:
    rdbx_snap_release(aTHX_ self);

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::Transaction

SV *
get(rdbx_txn *self, SV *key, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_txn_get(aTHX_ self, key, opts, 0);
  OUTPUT:
    RETVAL

SV *
get_for_update(rdbx_txn *self, SV *key, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_txn_get(aTHX_ self, key, opts, 1);
  OUTPUT:
    RETVAL

void
put(rdbx_txn *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_txn_write(aTHX_ self, RDBX_OP_PUT, key, value, opts);

void
merge(rdbx_txn *self, SV *key, SV *value, SV *opts = NULL)
  CODE:
    rdbx_txn_write(aTHX_ self, RDBX_OP_MERGE, key, value, opts);

void
delete(rdbx_txn *self, SV *key, SV *opts = NULL)
  CODE:
    rdbx_txn_write(aTHX_ self, RDBX_OP_DELETE, key, NULL, opts);

SV *
iterator(rdbx_txn *self, SV *opts = NULL)
  CODE:
    RETVAL = rdbx_txn_iterator(aTHX_ self, opts);
  OUTPUT:
    RETVAL

void
commit(rdbx_txn *self)
  CODE:
    rdbx_txn_commit(aTHX_ self);

void
rollback(rdbx_txn *self)
  CODE:
    rdbx_txn_rollback(aTHX_ self);

void
set_savepoint(rdbx_txn *self)
  CODE:
    rdbx_txn_set_savepoint(aTHX_ self);

void
rollback_to_savepoint(rdbx_txn *self)
  CODE:
    rdbx_txn_rollback_to_savepoint(aTHX_ self);

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::BackupEngine

SV *
_open(SV *class, const char *dir)
  CODE:
    PERL_UNUSED_VAR(class);
    RETVAL = rdbx_backup_open(aTHX_ dir);
  OUTPUT:
    RETVAL

void
_create_new_backup(rdbx_backup *self, rdbx_handle *db, int flush)
  CODE:
    rdbx_backup_create(aTHX_ self, db, flush);

void
_purge_old_backups(rdbx_backup *self, UV keep)
  CODE:
    rdbx_backup_purge(aTHX_ self, keep);

void
_verify_backup(rdbx_backup *self, UV id)
  CODE:
    rdbx_backup_verify(aTHX_ self, id);

void
_restore(rdbx_backup *self, SV *id, const char *db_dir, const char *wal_dir, int keep_log_files)
  CODE:
    rdbx_backup_restore(aTHX_ self, id, db_dir, wal_dir, keep_log_files);

SV *
backup_info(rdbx_backup *self)
  CODE:
    RETVAL = rdbx_backup_info(aTHX_ self);
  OUTPUT:
    RETVAL

MODULE = RocksDB::XS  PACKAGE = RocksDB::XS::SstFileWriter

SV *
_new(SV *class, const char *opts)
  CODE:
    PERL_UNUSED_VAR(class);
    RETVAL = rdbx_sst_new(aTHX_ opts);
  OUTPUT:
    RETVAL

void
open(rdbx_sst *self, const char *file)
  CODE:
    rdbx_sst_open(aTHX_ self, file);

void
put(rdbx_sst *self, SV *key, SV *value)
  CODE:
    rdbx_sst_op(aTHX_ self, RDBX_OP_PUT, key, value);

void
merge(rdbx_sst *self, SV *key, SV *value)
  CODE:
    rdbx_sst_op(aTHX_ self, RDBX_OP_MERGE, key, value);

void
delete(rdbx_sst *self, SV *key)
  CODE:
    rdbx_sst_op(aTHX_ self, RDBX_OP_DELETE, key, NULL);

void
delete_range(rdbx_sst *self, SV *start, SV *limit)
  CODE:
    rdbx_sst_op(aTHX_ self, RDBX_OP_DELETE_RANGE, start, limit);

void
finish(rdbx_sst *self)
  CODE:
    rdbx_sst_finish(aTHX_ self);

SV *
file_size(rdbx_sst *self)
  CODE:
    RETVAL = rdbx_sst_file_size(aTHX_ self);
  OUTPUT:
    RETVAL
