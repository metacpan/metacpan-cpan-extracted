/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
 * version 2.0. */

/* All marshalling between Perl and the RocksDB C API lives in rocksdbxs.c; XS.xs only forwards to these
 * functions. See docs/Design.md for the lifetime model. */

#ifndef ROCKSDBXS_H
#define ROCKSDBXS_H

/* The RocksDB C API before Perl's headers, so its prototypes are never touched by Perl's macros. */
#include <rocksdb/c.h>

#include "EXTERN.h"
#include "perl.h"

#include <sys/types.h>

#define RDBX_PLAIN 0
#define RDBX_OPTIMISTIC 1
#define RDBX_PESSIMISTIC 2

/* put, merge, delete, single_delete and delete_range differ only in the final call */
enum { RDBX_OP_PUT, RDBX_OP_MERGE, RDBX_OP_DELETE, RDBX_OP_SINGLE_DELETE, RDBX_OP_DELETE_RANGE };

/* Bytewise order of the keys of a range (0 if they are equal) */
#define RDBX_ASCENDING 1
#define RDBX_DESCENDING 2

/* What an object wraps */
enum { RDBX_T_HANDLE, RDBX_T_BATCH, RDBX_T_ITER, RDBX_T_SNAP, RDBX_T_TXN, RDBX_T_BACKUP, RDBX_T_SST };

#define RDBX_READ_WRITE 0
#define RDBX_READ_ONLY 1
#define RDBX_SECONDARY 2

typedef struct {
  rocksdb_column_family_handle_t *cf; /* NULL once closed, or dropped and no longer used by iterators */
  char *name;
  int dropped;
  int iters;   /* open iterators, except those of transactions */
  int merges;  /* has a merge operator */
  int reverse; /* sorted by the reverse bytewise comparator */
} rdbx_family;

/* One open database. Shared by every Perl object that uses it and reference counted in C, so the order in which
 * Perl destroys those objects (random during global destruction) never matters. */
typedef struct {
  int refcnt;   /* Perl objects pointing here; memory is freed at 0 */
  int pins;     /* live iterators, snapshots and transactions; close() refuses while > 0 */
  int closed;   /* native database is gone (explicit close or last reference dropped) */
  int kind;     /* RDBX_PLAIN, RDBX_OPTIMISTIC or RDBX_PESSIMISTIC */
  int mode;     /* RDBX_READ_WRITE, RDBX_READ_ONLY or RDBX_SECONDARY */
  int ttl;      /* seconds for column families created later, -1 without TTL */
  int txn_iters; /* open transaction iterators; they point at column family handles, so dropping waits for 0 */
  pid_t pid;    /* process that opened it; a forked child must not touch it */
  rocksdb_t *db; /* plain database, or the base database of a transaction database */
  rocksdb_transactiondb_t *tdb;
  rocksdb_optimistictransactiondb_t *odb;
  rocksdb_options_t *options; /* kept for statistics */
  int ncf;
  int cfcap;
  rdbx_family *families;
  int merge_base; /* the same flags for the database options, which column families inherit */
  int reverse_base;
  int no_snapshots; /* a column family uses inplace_update_support */
} rdbx_db;

/* What a RocksDB::XS or RocksDB::XS::ColumnFamily object points to. The database object is column family 0. */
typedef struct {
  rdbx_db *d;
  int idx;
} rdbx_handle;

typedef struct {
  int refcnt; /* the Perl object plus iterators reading through it */
  int released;
  rdbx_db *d;
  const rocksdb_snapshot_t *snap;
} rdbx_snap;

typedef struct {
  int refcnt; /* the Perl object plus iterators reading through it */
  int done;   /* committed or rolled back */
  int validates; /* pessimistic with set_snapshot, see rdbx_check_validate */
  UV writes;  /* counts writes, which can move the values iterators point at */
  rdbx_db *d;
  rocksdb_transaction_t *txn;
} rdbx_txn;

typedef struct {
  rdbx_db *d;
  rdbx_snap *snap;
  rdbx_txn *txn;
  int idx; /* column family, unused with a transaction */
  UV writes; /* of the transaction, when last positioned */
  rocksdb_iterator_t *it;
  rocksdb_readoptions_t *ro;
  char *lower; /* RocksDB only keeps pointers to the bounds, so we own copies */
  char *upper;
} rdbx_iter;

typedef struct {
  rocksdb_writebatch_t *b;
  rdbx_db *d; /* database of the column families used, NULL until one is; holds a reference */
  int single_deletes; /* has any, which not every kind of database can handle in a batch */
  int default_merges; /* has merges without a column family, checked when written */
  int default_ranges; /* orders of the range deletions without one, checked when written */
  char *used;         /* by column family index, 1 if the batch writes to it */
  int nused;
} rdbx_batch;

typedef struct {
  pid_t pid;
  rocksdb_backup_engine_t *be;
} rdbx_backup;

typedef struct {
  pid_t pid;
  int merges; /* has a merge operator */
  rocksdb_options_t *options;
  rocksdb_envoptions_t *env;
  rocksdb_sstfilewriter_t *w;
} rdbx_sst;

/* Errors and object plumbing (also used by the typemap) */
void         rdbx_throw(pTHX_ char *err);
void         rdbx_throw_msg(pTHX_ const char *message);
void         rdbx_croak(pTHX_ const char *fmt, ...) __attribute__format__(__printf__, pTHX_1, pTHX_2);
void        *rdbx_unwrap(pTHX_ SV *sv, int type, const char *what);
const char  *rdbx_str(pTHX_ SV *sv, const char *what);
const char  *rdbx_name(pTHX_ SV *sv, const char *what);

/* Database */
void rdbx_boot(pTHX);
int rdbx_names_option(const char *optstr, const char *name);
SV *rdbx_open(pTHX_ const char *path, int kind, int mode, const char *secondary, int ttl, const char *dbopts, AV *cfnames,
              AV *cfopts, int statistics, AV *txnopts);
SV *rdbx_list_column_families(pTHX_ const char *path, const char *opts);
void rdbx_destroy_db(pTHX_ const char *path, const char *opts);
void rdbx_repair_db(pTHX_ const char *path, const char *opts);
void rdbx_handle_free(pTHX_ rdbx_handle *h);
void rdbx_close(pTHX_ rdbx_handle *h);
int rdbx_is_closed(pTHX_ rdbx_handle *h);

SV *rdbx_get(pTHX_ rdbx_handle *h, SV *key, SV *opts);
void rdbx_write_op(pTHX_ rdbx_handle *h, int op, SV *key, SV *value, SV *opts);
void rdbx_delete_range(pTHX_ rdbx_handle *h, SV *start, SV *limit, SV *opts);
SV *rdbx_multi_get(pTHX_ rdbx_handle *h, SV *keys, SV *opts);
int rdbx_key_may_exist(pTHX_ rdbx_handle *h, SV *key, SV *opts);
SV *rdbx_iterator(pTHX_ rdbx_handle *h, SV *opts);
SV *rdbx_approximate_sizes(pTHX_ rdbx_handle *h, SV *ranges);
void rdbx_flush(pTHX_ rdbx_handle *h, SV *opts);
void rdbx_compact_range(pTHX_ rdbx_handle *h, SV *start, SV *limit);
SV *rdbx_property(pTHX_ rdbx_handle *h, const char *name);
SV *rdbx_property_int(pTHX_ rdbx_handle *h, const char *name);
void rdbx_ingest(pTHX_ rdbx_handle *h, SV *files, SV *opts);
SV *rdbx_cf_name(pTHX_ rdbx_handle *h);

void rdbx_write(pTHX_ rdbx_handle *h, rdbx_batch *b, SV *opts);
SV *rdbx_snapshot(pTHX_ rdbx_handle *h);
void rdbx_flush_wal(pTHX_ rdbx_handle *h, SV *sync);
SV *rdbx_statistics(pTHX_ rdbx_handle *h);
SV *rdbx_latest_sequence_number(pTHX_ rdbx_handle *h);
SV *rdbx_column_family(pTHX_ rdbx_handle *h, const char *name);
SV *rdbx_create_column_family(pTHX_ rdbx_handle *h, const char *name, const char *opts);
void rdbx_drop_column_family(pTHX_ rdbx_handle *h, rdbx_handle *cf);
SV *rdbx_column_families(pTHX_ rdbx_handle *h);
void rdbx_try_catch_up_with_primary(pTHX_ rdbx_handle *h);
void rdbx_checkpoint(pTHX_ rdbx_handle *h, const char *dir, SV *log_size_for_flush);
SV *rdbx_begin_transaction(pTHX_ rdbx_handle *h, SV *opts);

/* WriteBatch */
SV *rdbx_batch_new(pTHX_ SV *data);
void rdbx_batch_free(pTHX_ rdbx_batch *b);
void rdbx_batch_op(pTHX_ rdbx_batch *b, int op, SV *key, SV *value, SV *opts);
int rdbx_batch_count(pTHX_ rdbx_batch *b);
void rdbx_batch_clear(pTHX_ rdbx_batch *b);
SV *rdbx_batch_data(pTHX_ rdbx_batch *b);

/* Iterator */
void rdbx_iter_free(pTHX_ rdbx_iter *it);
int rdbx_iter_valid(pTHX_ rdbx_iter *it);
void rdbx_iter_seek(pTHX_ rdbx_iter *it, SV *key);
void rdbx_iter_seek_for_prev(pTHX_ rdbx_iter *it, SV *key);
void rdbx_iter_seek_to_first(pTHX_ rdbx_iter *it);
void rdbx_iter_seek_to_last(pTHX_ rdbx_iter *it);
void rdbx_iter_next(pTHX_ rdbx_iter *it);
void rdbx_iter_prev(pTHX_ rdbx_iter *it);
SV *rdbx_iter_key(pTHX_ rdbx_iter *it);
SV *rdbx_iter_value(pTHX_ rdbx_iter *it);
void rdbx_iter_refresh(pTHX_ rdbx_iter *it);

/* Snapshot */
void rdbx_snap_free(pTHX_ rdbx_snap *s);
void rdbx_snap_release(pTHX_ rdbx_snap *s);

/* Transaction */
void rdbx_txn_free(pTHX_ rdbx_txn *t);
SV *rdbx_txn_get(pTHX_ rdbx_txn *t, SV *key, SV *opts, int for_update);
void rdbx_txn_write(pTHX_ rdbx_txn *t, int op, SV *key, SV *value, SV *opts);
SV *rdbx_txn_iterator(pTHX_ rdbx_txn *t, SV *opts);
void rdbx_txn_commit(pTHX_ rdbx_txn *t);
void rdbx_txn_rollback(pTHX_ rdbx_txn *t);
void rdbx_txn_set_savepoint(pTHX_ rdbx_txn *t);
void rdbx_txn_rollback_to_savepoint(pTHX_ rdbx_txn *t);

/* BackupEngine */
SV *rdbx_backup_open(pTHX_ const char *dir);
void rdbx_backup_free(pTHX_ rdbx_backup *b);
void rdbx_backup_create(pTHX_ rdbx_backup *b, rdbx_handle *h, int flush);
void rdbx_backup_purge(pTHX_ rdbx_backup *b, UV keep);
void rdbx_backup_verify(pTHX_ rdbx_backup *b, UV id);
void rdbx_backup_restore(pTHX_ rdbx_backup *b, SV *id, const char *db_dir, const char *wal_dir, int keep_log_files);
SV *rdbx_backup_info(pTHX_ rdbx_backup *b);

/* SstFileWriter */
SV *rdbx_sst_new(pTHX_ const char *opts);
void rdbx_sst_free(pTHX_ rdbx_sst *s);
void rdbx_sst_open(pTHX_ rdbx_sst *s, const char *file);
void rdbx_sst_op(pTHX_ rdbx_sst *s, int op, SV *key, SV *value);
void rdbx_sst_finish(pTHX_ rdbx_sst *s);
SV *rdbx_sst_file_size(pTHX_ rdbx_sst *s);

#endif
