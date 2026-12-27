/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
 * version 2.0. */

/* The one place that speaks both Perl and RocksDB. Rules that keep it safe:
 *
 * - Anything that can croak (argument checks, SvPVbyte, option parsing) happens before any RocksDB object is
 *   allocated, and RocksDB errors are only thrown after cleanup. So a croak never leaks native memory.
 * - Reading arguments can run Perl code (tied hashes, overloaded objects), which might close the database. So they are
 *   read first, and only then do we check that everything is still open and fetch native handles.
 * - Native handles are reference counted here, not by Perl. A child (iterator, snapshot, transaction) keeps its
 *   database alive, and the database is closed when the last reference is gone.
 * - A forked child never touches native state that belongs to its parent. RocksDB's background threads do not
 *   exist in the child, so closing there could hang. We leak instead.
 *
 * See docs/Design.md for the longer explanation. */

#define PERL_NO_GET_CONTEXT
#include "rocksdbxs.h"

#include "XSUB.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifndef WIN32
#include <pthread.h>
#define RDBX_HAS_FORK 1
#endif

#define CLASS_DB "RocksDB::XS"
#define CLASS_CF "RocksDB::XS::ColumnFamily"
#define CLASS_BATCH "RocksDB::XS::WriteBatch"
#define CLASS_ITER "RocksDB::XS::Iterator"
#define CLASS_SNAP "RocksDB::XS::Snapshot"
#define CLASS_TXN "RocksDB::XS::Transaction"
#define CLASS_BACKUP "RocksDB::XS::BackupEngine"
#define CLASS_SST "RocksDB::XS::SstFileWriter"
#define CLASS_ERROR "RocksDB::XS::Error"

/* ------------------------------------------------------------------------------------------------------------------
 * Errors
 * --------------------------------------------------------------------------------------------------------------- */

/* RocksDB's C API only returns Status::ToString(), so the code is recovered from its fixed prefix. */
static const struct {
  const char *prefix;
  const char *code;
} rdbx_codes[] = {{"NotFound", "NotFound"},
                  {"Corruption", "Corruption"},
                  {"Not implemented", "NotSupported"},
                  {"Invalid argument", "InvalidArgument"},
                  {"IO error", "IOError"},
                  {"Merge in progress", "MergeInProgress"},
                  {"Result incomplete", "Incomplete"},
                  {"Shutdown in progress", "ShutdownInProgress"},
                  {"Operation timed out", "TimedOut"},
                  {"Operation aborted", "Aborted"},
                  {"Resource busy", "Busy"},
                  {"Operation expired", "Expired"},
                  {"Operation failed. Try again.", "TryAgain"},
                  {"Compaction too large", "CompactionTooLarge"},
                  {"Column family dropped", "ColumnFamilyDropped"},
                  {NULL, NULL}};

/* Both kinds of failure are raised from Perl (RocksDB::XS::Error), which reports the location of the first caller
 * outside of RocksDB::XS, like Carp does. */
static void rdbx_call_die(pTHX_ const char *sub, SV *a, SV *b) {
  dSP;
  PUSHMARK(SP);
  XPUSHs(a);
  if (b) XPUSHs(b);
  PUTBACK;
  call_pv(sub, G_DISCARD | G_VOID);
  croak("%s did not die", sub); /* not reached */
}

/* Misuse of the API: a plain string exception. */
void rdbx_croak(pTHX_ const char *fmt, ...) {
  va_list args;
  SV     *msg = sv_2mortal(newSVpvs("RocksDB::XS: "));
  va_start(args, fmt);
  sv_vcatpvf(msg, fmt, &args);
  va_end(args);
  rdbx_call_die(aTHX_ "RocksDB::XS::Error::_croak", msg, NULL);
}

/* A RocksDB status message: a RocksDB::XS::Error object. */
void rdbx_throw_msg(pTHX_ const char *message) {
  const char *code = "Unknown";
  int         i;

  for (i = 0; rdbx_codes[i].prefix; i++) {
    size_t len = strlen(rdbx_codes[i].prefix);
    if (strncmp(message, rdbx_codes[i].prefix, len) == 0) {
      code = rdbx_codes[i].code;
      break;
    }
  }
  rdbx_call_die(aTHX_ "RocksDB::XS::Error::_throw", sv_2mortal(newSVpv(code, 0)), sv_2mortal(newSVpv(message, 0)));
}

/* Takes ownership of err (allocated by RocksDB, so it must be released by RocksDB too) and throws. */
void rdbx_throw(pTHX_ char *err) {
  SV *msg = sv_2mortal(newSVpv(err, 0));
  rocksdb_free(err);
  rdbx_throw_msg(aTHX_ SvPVX(msg));
}

/* ------------------------------------------------------------------------------------------------------------------
 * Fork safety
 *
 * Opening a database (also repairing or destroying one) starts RocksDB's process-wide background thread pool
 * (Env::Default). A forked child inherits
 * the pool but not its threads, so background work (flushes, compactions) never runs there, and the pool's static
 * destructor aborts or hangs when the child exits, even if the child never used RocksDB. We cannot repair the pool,
 * so instead:
 *
 * - children of a process that opened a database refuse to open databases themselves, with a clear error, and
 * - such children leave through _exit() after Perl has shut down completely (END blocks, DESTROY, output flushed),
 *   skipping only the C++ static destructors, with Perl's exit status preserved.
 * --------------------------------------------------------------------------------------------------------------- */

static int rdbx_env_started = 0; /* this process (or an ancestor) opened, repaired or destroyed a database */
static int rdbx_inherited   = 0; /* we are a forked child of such a process */
static int rdbx_have_status = 0;
static int rdbx_status      = 0;
static pid_t rdbx_pid       = 0; /* cached by rdbx_boot, refreshed in forked children; 0: ask getpid() */

/* glibc no longer caches the pid, and objects check it on every call */
static pid_t rdbx_getpid(void) {
  return rdbx_pid ? rdbx_pid : getpid();
}

#ifdef RDBX_HAS_FORK
static int rdbx_exit_hook = 0;

static void rdbx_child_exit(void) {
  if (!rdbx_have_status) return; /* Perl did not shut down normally, nothing we can safely do */
  fflush(NULL);
  _exit(rdbx_status);
}

/* Only sets a flag: very little is safe to call between fork and exec */
static void rdbx_atfork_child(void) {
  rdbx_pid = getpid(); /* async-signal-safe */
  if (rdbx_env_started) rdbx_inherited = 1;
}
#endif

/* Runs at the end of perl_destruct(), when the final exit status is known */
static void rdbx_record_status(pTHX_ void *unused) {
  PERL_UNUSED_ARG(unused);
  rdbx_status      = STATUS_EXIT;
  rdbx_have_status = 1;
#ifdef RDBX_HAS_FORK
  /* atexit handlers run in reverse order of registration, so this runs before RocksDB's static destructors */
  if (rdbx_inherited && !rdbx_exit_hook && atexit(rdbx_child_exit) == 0) rdbx_exit_hook = 1;
#endif
}

void rdbx_boot(pTHX) {
#ifdef RDBX_HAS_FORK
  static int registered = 0;
  if (!registered && pthread_atfork(NULL, NULL, rdbx_atfork_child) == 0) {
    registered = 1;
    rdbx_pid   = getpid(); /* only cached when children refresh it */
  }
#endif
  perl_atexit(rdbx_record_status, NULL);
}

static void rdbx_env_check(pTHX) {
  if (rdbx_inherited)
    rdbx_croak(aTHX_ "cannot open a database in a process forked from one that already opened a database, "
                     "RocksDB's background threads do not survive fork (open databases after forking instead)");
}

/* ------------------------------------------------------------------------------------------------------------------
 * Small helpers
 * --------------------------------------------------------------------------------------------------------------- */

/* By RDBX_T_* */
static const char *const rdbx_types[] = {
  CLASS_DB " or " CLASS_CF, CLASS_BATCH, CLASS_ITER, CLASS_SNAP, CLASS_TXN, CLASS_BACKUP, CLASS_SST};

/* Runs when Perl frees the object, so never while a call still uses it (see rdbx_keep) */
static int rdbx_magic_free(pTHX_ SV *sv, MAGIC *mg) {
  void *ptr = mg->mg_ptr;
  PERL_UNUSED_ARG(sv);
  switch (mg->mg_private) {
    case RDBX_T_HANDLE: rdbx_handle_free(aTHX_ (rdbx_handle *)ptr); break;
    case RDBX_T_BATCH: rdbx_batch_free(aTHX_ (rdbx_batch *)ptr); break;
    case RDBX_T_ITER: rdbx_iter_free(aTHX_ (rdbx_iter *)ptr); break;
    case RDBX_T_SNAP: rdbx_snap_free(aTHX_ (rdbx_snap *)ptr); break;
    case RDBX_T_TXN: rdbx_txn_free(aTHX_ (rdbx_txn *)ptr); break;
    case RDBX_T_BACKUP: rdbx_backup_free(aTHX_ (rdbx_backup *)ptr); break;
    case RDBX_T_SST: rdbx_sst_free(aTHX_ (rdbx_sst *)ptr); break;
  }
  return 0;
}

static const MGVTBL rdbx_vtbl = {NULL, NULL, NULL, NULL, rdbx_magic_free, NULL, NULL, NULL};

/* The native pointer lives in magic, which Perl code can neither change nor copy */
static SV *rdbx_wrap(pTHX_ void *ptr, int type, const char *class) {
  SV *rv = sv_setref_iv(newSV(0), class, 0);
  sv_magicext(SvRV(rv), NULL, PERL_MAGIC_ext, &rdbx_vtbl, (const char *)ptr, 0)->mg_private = (U16)type;
  return rv;
}

/* Reading the other arguments can run Perl code that drops the last reference to an object, array or hash we are working
 * with, so it has to live until the end of the statement. */
static void rdbx_keep(pTHX_ SV *sv) {
  sv_2mortal(SvREFCNT_inc_simple_NN(SvRV(sv)));
}

/* Returns the native pointer of one of our objects, or croaks. Used by the typemap too. */
void *rdbx_unwrap(pTHX_ SV *sv, int type, const char *what) {
  MAGIC *mg = sv_isobject(sv) ? mg_findext(SvRV(sv), PERL_MAGIC_ext, &rdbx_vtbl) : NULL;
  if (!mg || mg->mg_private != type) rdbx_croak(aTHX_ "%s must be a %s object", what, rdbx_types[type]);
  rdbx_keep(aTHX_ sv);
  return mg->mg_ptr;
}

static SV *rdbx_u64(pTHX_ uint64_t v) {
#if UVSIZE >= 8
  return newSVuv((UV)v);
#else
  return newSVnv((NV)v); /* exact up to 2**53 on 32-bit perls */
#endif
}

/* Arguments are always copied, because reading a later one can run Perl code that changes or frees the buffer we still
 * point to, as in put($tied, $tied) or put($key, $object). It also runs get magic ($1, tied scalars) exactly once. */
static const char *rdbx_bytes(pTHX_ SV *sv, STRLEN *len, const char *what) {
  if (sv) sv = sv_mortalcopy(sv);
  if (!sv || !SvOK(sv)) rdbx_croak(aTHX_ "%s must be defined", what);
  return SvPVbyte(sv, *len);
}

/* Optional bytes: NULL for undef. */
static const char *rdbx_opt_bytes(pTHX_ SV *sv, STRLEN *len) {
  *len = 0;
  if (sv) sv = sv_mortalcopy(sv);
  if (!sv || !SvOK(sv)) return NULL;
  return SvPVbyte(sv, *len);
}

/* C strings end at the first zero byte, so "db\0x" would silently mean "db". */
static const char *rdbx_check_zero(pTHX_ const char *str, STRLEN len, const char *what) {
  if (memchr(str, 0, len)) rdbx_croak(aTHX_ "%s must not contain zero bytes", what);
  return str;
}

/* Paths and option strings, with the same bytes Perl's own open would use. Used by the typemap too. */
const char *rdbx_str(pTHX_ SV *sv, const char *what) {
  STRLEN      len;
  const char *str;
  sv = sv_mortalcopy(sv); /* see rdbx_bytes */
  if (!SvOK(sv)) rdbx_croak(aTHX_ "%s must be defined", what);
  str = SvPV(sv, len);
  return rdbx_check_zero(aTHX_ str, len, what);
}

/* Names are bytes, like keys. */
const char *rdbx_name(pTHX_ SV *sv, const char *what) {
  STRLEN      len;
  const char *str = rdbx_bytes(aTHX_ sv, &len, what);
  return rdbx_check_zero(aTHX_ str, len, what);
}

/* Splits an optional options hash into slots by name. Unknown keys croak, so typos never do nothing. The values are
 * copies, because reading one can run Perl code that changes or frees the others. */
static void rdbx_opts(pTHX_ SV *opts, const char *const *names, SV **slots, const char *what) {
  HV *hv;
  HE *he;
  int n;

  for (n = 0; names[n]; n++) slots[n] = NULL;
  if (opts) SvGETMAGIC(opts);
  if (!opts || !SvOK(opts)) return;
  if (!SvROK(opts) || SvTYPE(SvRV(opts)) != SVt_PVHV) rdbx_croak(aTHX_ "%s must be a hash reference", what);

  rdbx_keep(aTHX_ opts);
  hv = (HV *)SvRV(opts);
  hv_iterinit(hv);
  while ((he = hv_iternext(hv))) {
    I32   klen;
    char *key = hv_iterkey(he, &klen);
    int   i;
    for (i = 0; names[i]; i++) {
      if ((I32)strlen(names[i]) == klen && memEQ(key, names[i], klen)) {
        slots[i] = sv_mortalcopy(hv_iterval(hv, he)); /* values of tied hashes are only fetched here */
        break;
      }
    }
    if (!names[i]) rdbx_croak(aTHX_ "unknown %s '%s'", what, key);
  }
}

/* -1 for "not given", so RocksDB's own default stays in place. */
static int rdbx_tri(pTHX_ SV *sv) {
  if (!sv || !SvOK(sv)) return -1;
  return SvTRUE(sv) ? 1 : 0;
}

/* IV_MIN for "not given". Perl would turn "5s" into 5 and 0.5 into 0. */
static IV rdbx_int(pTHX_ SV *sv, const char *what) {
  if (!sv || !SvOK(sv)) return IV_MIN;
  if (!looks_like_number(sv) || SvNV(sv) != (NV)SvIV(sv)) rdbx_croak(aTHX_ "%s must be an integer", what);
  return SvIV(sv);
}

/* 0 for "not given" */
static UV rdbx_size(pTHX_ SV *sv, const char *what) {
  IV v = rdbx_int(aTHX_ sv, what);
  if (v == IV_MIN) return 0;
  if (v < 0) rdbx_croak(aTHX_ "%s must not be negative", what);
  return (UV)v;
}

/* RocksDB computes the size of an entry in 32 bits. Larger ones overflow its buffers, also when the log is replayed, so
 * the database could not be opened again. The 64 bytes are more than it adds to every entry. */
static void rdbx_check_size(pTHX_ STRLEN klen, STRLEN vlen) {
  if ((uint64_t)klen > UINT32_MAX - 64 || (uint64_t)vlen > UINT32_MAX - 64 - (uint64_t)klen)
    rdbx_croak(aTHX_ "keys and values must together be smaller than 4 GB");
}

/* ------------------------------------------------------------------------------------------------------------------
 * Database lifetime
 * --------------------------------------------------------------------------------------------------------------- */

static int rdbx_forked(rdbx_db *d) {
  return rdbx_getpid() != d->pid;
}

static void rdbx_check(pTHX_ rdbx_db *d) {
  if (d->closed) rdbx_croak(aTHX_ "database is closed");
  if (rdbx_forked(d)) rdbx_croak(aTHX_ "database handle was opened in another process, reopen it after fork");
}

static void rdbx_check_writable(pTHX_ rdbx_db *d) {
  rdbx_check(aTHX_ d);
  if (d->mode != RDBX_READ_WRITE) rdbx_croak(aTHX_ "database was opened read-only");
}

/* Pessimistic transaction databases lock keys, so writes must not bypass them through the base database. */
static void rdbx_check_not_pessimistic(pTHX_ rdbx_db *d, const char *what) {
  if (d->kind == RDBX_PESSIMISTIC) rdbx_croak(aTHX_ "%s is not supported with pessimistic transactions", what);
}

/* Range deletions and ingested files would defeat the conflict checks of optimistic transactions, which only look at
 * memtables. RocksDB refuses range deletions itself, but silently loses updates with ingestion. */
static void rdbx_check_no_transactions(pTHX_ rdbx_db *d, const char *what) {
  if (d->kind != RDBX_PLAIN) rdbx_croak(aTHX_ "%s is not supported with transactions", what);
}

/* With inplace_update_support in any column family, RocksDB hands out empty snapshots. Reads then return current data,
 * and transactions miss conflicts.
 * shortcut: stays set after dropping that column family, until the database is reopened. Track it per column family if
 * that ever matters. */
static void rdbx_check_snapshots(pTHX_ rdbx_db *d) {
  if (d->no_snapshots) rdbx_croak(aTHX_ "snapshots are not supported with inplace_update_support");
}

/* In-place updates keep the old sequence number, so commits would not notice them as conflicts */
static void rdbx_check_optimistic(pTHX_ int inplace) {
  if (inplace) rdbx_croak(aTHX_ "optimistic transactions are not supported with inplace_update_support");
}

/* What RocksDB trims around names and values in option strings */
#define RDBX_SPACE " \t\n\r\f\v"

/* The "id" among the options at the start of p, which end at the closing brace (or the first ";" without braces), or
 * NULL */
static const char *rdbx_opt_id(const char *p, int braces) {
  int depth = 0, start = 1;
  for (; *p; p++) {
    if (start && strncmp(p, "id", 2) == 0) {
      const char *v = p + 2 + strspn(p + 2, RDBX_SPACE);
      if (*v == '=') return v + 1 + strspn(v + 1, RDBX_SPACE);
    }
    if (*p == '{') depth++;
    else if (*p == '}' && depth-- == 0) return NULL;
    else if (*p == ';' && !braces) return NULL;
    start = depth == 0 && (*p == ';' || (start && strchr(RDBX_SPACE, *p)));
  }
  return NULL;
}

/* The value of an option in an option string, or NULL. The last one wins, and "name={id=value}" and "name.id=value"
 * mean the same as "name=value". */
static const char *rdbx_opt_value(const char *optstr, const char *name) {
  const char *p = optstr, *found = NULL;
  size_t      len = strlen(name);
  while ((p = strstr(p, name))) {
    int         start = p == optstr || strchr(";{" RDBX_SPACE, p[-1]) != NULL;
    const char *value, *id;
    p += len;
    if (!start) continue;
    if (strncmp(p, ".id", 3) == 0) p += 3;
    p += strspn(p, RDBX_SPACE);
    if (*p != '=') continue;
    value = ++p;
    p += strspn(p, "{" RDBX_SPACE);
    id    = rdbx_opt_id(p, memchr(value, '{', p - value) != NULL);
    found = id ? id : p;
  }
  return found;
}

/* 1 if an option has a value, -1 if it is empty, 0 if it is not there */
int rdbx_names_option(const char *optstr, const char *name) {
  const char *v = rdbx_opt_value(optstr, name);
  if (!v) return 0;
  return *v && !strchr(";}", *v) ? 1 : -1;
}

/* Merge operators and comparators can only be set by name, in an option string */
static int rdbx_names_merge(const char *optstr, int inherited) {
  int named = rdbx_names_option(optstr, "merge_operator");
  if (!named) return inherited;
  return named > 0 && strncmp(rdbx_opt_value(optstr, "merge_operator"), "nullptr", 7) != 0;
}

static int rdbx_names_reverse(const char *optstr, int inherited) {
  static const char reverse[] = "rocksdb.ReverseBytewiseComparator";
  const char       *v         = rdbx_opt_value(optstr, "comparator");
  return v ? strncmp(v, reverse, sizeof(reverse) - 1) == 0 : inherited;
}

/* These comparators need a timestamp with every key, which we have no way to pass. Direct calls fail, but batches would
 * silently lose writes. */
static void rdbx_check_comparator(pTHX_ const char *optstr) {
  static const char suffix[] = ".u64ts";
  const char       *v        = rdbx_opt_value(optstr, "comparator");
  size_t            len      = v ? strcspn(v, ";}" RDBX_SPACE) : 0, slen = sizeof(suffix) - 1;
  if (len >= slen && memEQ(v + len - slen, suffix, slen))
    rdbx_croak(aTHX_ "comparators with timestamps are not supported");
}

static int rdbx_range_order(const char *s, STRLEN slen, const char *l, STRLEN llen) {
  int cmp = memcmp(s, l, slen < llen ? slen : llen);
  if (cmp == 0) cmp = slen < llen ? -1 : slen > llen;
  return cmp < 0 ? RDBX_ASCENDING : cmp > 0 ? RDBX_DESCENDING : 0;
}

/* RocksDB only notices reversed range deletions after writing to the WAL, and then refuses all writes until the database
 * is reopened. The order is 0 without a range. */
static void rdbx_check_order(pTHX_ rdbx_db *d, int idx, int order) {
  if (order & (d->families[idx].reverse ? RDBX_ASCENDING : RDBX_DESCENDING))
    rdbx_throw_msg(aTHX_ "Invalid argument: end key comes before start key");
}

/* RocksDB only checks this for direct merges on plain and optimistic databases. Everywhere else (batches, transactions,
 * TTL and pessimistic databases) it fails after writing to the WAL, and then refuses all writes until the database is
 * reopened. */
static void rdbx_check_merge(pTHX_ rdbx_db *d, int idx) {
  if (!d->families[idx].merges) rdbx_throw_msg(aTHX_ "Not implemented: Provide a merge_operator when opening DB");
}

static void rdbx_shutdown(rdbx_db *d) {
  int i;
  if (d->closed) return;
  d->closed = 1;
  if (rdbx_forked(d)) return; /* leak on purpose, see top of file */

  for (i = 0; i < d->ncf; i++) {
    if (d->families[i].cf) rocksdb_column_family_handle_destroy(d->families[i].cf);
    d->families[i].cf = NULL;
  }
  if (d->kind == RDBX_PESSIMISTIC) {
    rocksdb_transactiondb_close_base_db(d->db);
    rocksdb_transactiondb_close(d->tdb);
  }
  else if (d->kind == RDBX_OPTIMISTIC) {
    rocksdb_optimistictransactiondb_close_base_db(d->db);
    rocksdb_optimistictransactiondb_close(d->odb);
  }
  else {
    rocksdb_close(d->db);
  }
  d->db  = NULL;
  d->tdb = NULL;
  d->odb = NULL;
}

static void rdbx_db_dec(rdbx_db *d) {
  int i;
  if (--d->refcnt > 0) return;
  rdbx_shutdown(d);
  if (!rdbx_forked(d) && d->options) rocksdb_options_destroy(d->options);
  for (i = 0; i < d->ncf; i++) Safefree(d->families[i].name);
  Safefree(d->families);
  Safefree(d);
}

static void rdbx_unpin(rdbx_db *d) {
  d->pins--;
  rdbx_db_dec(d);
}

static void rdbx_pin(rdbx_db *d) {
  d->refcnt++;
  d->pins++;
}

static SV *rdbx_new_handle(pTHX_ rdbx_db *d, int idx) {
  rdbx_handle *h;
  Newx(h, 1, rdbx_handle);
  h->d   = d;
  h->idx = idx;
  d->refcnt++;
  return rdbx_wrap(aTHX_ h, RDBX_T_HANDLE, idx == 0 ? CLASS_DB : CLASS_CF);
}

static void rdbx_add_cf(pTHX_ rdbx_db *d, const char *name, rocksdb_column_family_handle_t *cf, const char *optstr) {
  rdbx_family *f;
  if (d->ncf == d->cfcap) {
    d->cfcap = d->cfcap ? d->cfcap * 2 : 4;
    Renew(d->families, d->cfcap, rdbx_family);
  }
  f          = &d->families[d->ncf++];
  f->cf      = cf;
  f->name    = savepv(name);
  f->dropped = 0;
  f->iters   = 0;
  f->merges  = rdbx_names_merge(optstr, d->merge_base);
  f->reverse = rdbx_names_reverse(optstr, d->reverse_base);
}

static rocksdb_column_family_handle_t *rdbx_cf(pTHX_ rdbx_handle *h) {
  rdbx_family *f;
  rdbx_check(aTHX_ h->d);
  f = &h->d->families[h->idx];
  if (f->dropped) rdbx_croak(aTHX_ "column family '%s' has been dropped", f->name);
  return f->cf;
}

/* A column family passed inside a transaction's options hash. */
static rocksdb_column_family_handle_t *rdbx_cf_opt(pTHX_ SV *sv, rdbx_db *d) {
  rdbx_handle *h;
  if (!sv || !SvOK(sv)) return d->families[0].cf;
  h = (rdbx_handle *)rdbx_unwrap(aTHX_ sv, RDBX_T_HANDLE, "column_family");
  if (h->d != d) rdbx_croak(aTHX_ "column_family belongs to a different database");
  return rdbx_cf(aTHX_ h);
}

void rdbx_handle_free(pTHX_ rdbx_handle *h) {
  rdbx_db_dec(h->d);
  Safefree(h);
}

int rdbx_is_closed(pTHX_ rdbx_handle *h) {
  return h->d->closed;
}

void rdbx_close(pTHX_ rdbx_handle *h) {
  rdbx_db *d = h->d;
  if (d->closed) return;
  if (rdbx_forked(d)) rdbx_croak(aTHX_ "database handle was opened in another process, reopen it after fork");
  if (d->pins > 0)
    rdbx_croak(aTHX_ "cannot close database, %d iterator(s), snapshot(s) or transaction(s) still use it", d->pins);
  rdbx_shutdown(d);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Read and write options
 * --------------------------------------------------------------------------------------------------------------- */

typedef struct {
  rdbx_snap  *snap;
  int         fill_cache, verify_checksums, prefix_same_as_start, total_order_seek, tailing;
  UV          readahead_size;
  int         has_readahead;
  const char *lower, *upper;
  STRLEN      lower_len, upper_len;
  SV         *column_family; /* transactions only */
  int         exclusive;     /* get_for_update only, -1 when not given */
} rdbx_ro;

enum {
  RO_SNAPSHOT,
  RO_FILL_CACHE,
  RO_VERIFY_CHECKSUMS,
  RO_LOWER,
  RO_UPPER,
  RO_PREFIX_SAME_AS_START,
  RO_TOTAL_ORDER_SEEK,
  RO_READAHEAD_SIZE,
  RO_TAILING,
  RO_COLUMN_FAMILY,
  RO_EXCLUSIVE,
  RO_N
};

/* In RO_* order. The last two only exist for transactions. */
static const char *const rdbx_ro_names[] = {"snapshot",
                                                "fill_cache",
                                                "verify_checksums",
                                                "iterate_lower_bound",
                                                "iterate_upper_bound",
                                                "prefix_same_as_start",
                                                "total_order_seek",
                                                "readahead_size",
                                                "tailing",
                                                "column_family",
                                                "exclusive",
                                                NULL};

static void rdbx_ro_parse(pTHX_ SV *opts, rdbx_ro *ro, rdbx_db *d, int txn) {
  SV *s[RO_N + 1];
  rdbx_opts(aTHX_ opts, rdbx_ro_names, s, "read option");
  if (!txn && s[RO_COLUMN_FAMILY]) rdbx_croak(aTHX_ "unknown read option 'column_family'");
  if (!txn && s[RO_EXCLUSIVE]) rdbx_croak(aTHX_ "unknown read option 'exclusive'");

  ro->fill_cache           = rdbx_tri(aTHX_ s[RO_FILL_CACHE]);
  ro->verify_checksums     = rdbx_tri(aTHX_ s[RO_VERIFY_CHECKSUMS]);
  ro->prefix_same_as_start = rdbx_tri(aTHX_ s[RO_PREFIX_SAME_AS_START]);
  ro->total_order_seek     = rdbx_tri(aTHX_ s[RO_TOTAL_ORDER_SEEK]);
  ro->tailing              = rdbx_tri(aTHX_ s[RO_TAILING]);
  ro->has_readahead        = s[RO_READAHEAD_SIZE] && SvOK(s[RO_READAHEAD_SIZE]);
  ro->readahead_size       = rdbx_size(aTHX_ s[RO_READAHEAD_SIZE], "readahead_size");
  ro->lower                = rdbx_opt_bytes(aTHX_ s[RO_LOWER], &ro->lower_len);
  ro->upper                = rdbx_opt_bytes(aTHX_ s[RO_UPPER], &ro->upper_len);
  ro->column_family        = s[RO_COLUMN_FAMILY];
  ro->exclusive            = rdbx_tri(aTHX_ s[RO_EXCLUSIVE]);

  /* Last, because reading the others can run Perl code that releases it */
  ro->snap = NULL;
  if (s[RO_SNAPSHOT] && SvOK(s[RO_SNAPSHOT])) {
    ro->snap = (rdbx_snap *)rdbx_unwrap(aTHX_ s[RO_SNAPSHOT], RDBX_T_SNAP, "snapshot");
    if (ro->snap->released) rdbx_croak(aTHX_ "snapshot has been released");
    if (ro->snap->d != d) rdbx_croak(aTHX_ "snapshot belongs to a different database");
  }
}

/* Bounds are set by the caller, because only iterators need them to outlive this call. */
static rocksdb_readoptions_t *rdbx_ro_build(rdbx_ro *ro) {
  rocksdb_readoptions_t *r = rocksdb_readoptions_create();
  if (ro->snap) rocksdb_readoptions_set_snapshot(r, ro->snap->snap);
  if (ro->fill_cache >= 0) rocksdb_readoptions_set_fill_cache(r, (unsigned char)ro->fill_cache);
  if (ro->verify_checksums >= 0) rocksdb_readoptions_set_verify_checksums(r, (unsigned char)ro->verify_checksums);
  if (ro->prefix_same_as_start >= 0)
    rocksdb_readoptions_set_prefix_same_as_start(r, (unsigned char)ro->prefix_same_as_start);
  if (ro->total_order_seek >= 0) rocksdb_readoptions_set_total_order_seek(r, (unsigned char)ro->total_order_seek);
  if (ro->tailing >= 0) rocksdb_readoptions_set_tailing(r, (unsigned char)ro->tailing);
  if (ro->has_readahead) rocksdb_readoptions_set_readahead_size(r, (size_t)ro->readahead_size);
  return r;
}

typedef struct {
  int sync, disable_wal, no_slowdown, low_pri;
} rdbx_wo;

static const char *const rdbx_wo_names[] = {"sync", "disable_wal", "no_slowdown", "low_pri", NULL};

static void rdbx_wo_parse(pTHX_ SV *opts, rdbx_wo *wo) {
  SV *s[5];
  rdbx_opts(aTHX_ opts, rdbx_wo_names, s, "write option");
  wo->sync        = rdbx_tri(aTHX_ s[0]);
  wo->disable_wal = rdbx_tri(aTHX_ s[1]);
  wo->no_slowdown = rdbx_tri(aTHX_ s[2]);
  wo->low_pri     = rdbx_tri(aTHX_ s[3]);
}

static rocksdb_writeoptions_t *rdbx_wo_build(rdbx_wo *wo) {
  rocksdb_writeoptions_t *w = rocksdb_writeoptions_create();
  if (wo->sync >= 0) rocksdb_writeoptions_set_sync(w, (unsigned char)wo->sync);
  if (wo->disable_wal >= 0) rocksdb_writeoptions_disable_WAL(w, wo->disable_wal);
  if (wo->no_slowdown >= 0) rocksdb_writeoptions_set_no_slowdown(w, (unsigned char)wo->no_slowdown);
  if (wo->low_pri >= 0) rocksdb_writeoptions_set_low_pri(w, (unsigned char)wo->low_pri);
  return w;
}

/* Options from a RocksDB option string ("k=v;k2={a=b}"), on top of base (or the defaults). */
static rocksdb_options_t *rdbx_options(const rocksdb_options_t *base, const char *str, char **err) {
  rocksdb_options_t *defaults = NULL, *opts = rocksdb_options_create();
  if (!base) base = defaults = rocksdb_options_create();
  rocksdb_get_options_from_string(base, str ? str : "", opts, err);
  if (defaults) rocksdb_options_destroy(defaults);
  if (*err) {
    rocksdb_options_destroy(opts);
    return NULL;
  }
  return opts;
}

/* ------------------------------------------------------------------------------------------------------------------
 * Opening
 * --------------------------------------------------------------------------------------------------------------- */

SV *rdbx_open(pTHX_ const char *path, int kind, int mode, const char *secondary, int ttl, const char *dbopts, AV *cfnames,
              AV *cfopts, int statistics, AV *txnopts) {
  int                              n = (int)av_len(cfnames) + 1, i;
  const char                     **names;
  const char                     **cfstrs;
  rocksdb_options_t              **cfo;
  rocksdb_column_family_handle_t **handles;
  rocksdb_options_t               *opts;
  rocksdb_transactiondb_options_t *tdbo = NULL;
  int                             *ttls = NULL;
  IV                               txn[4] = {IV_MIN, IV_MIN, IV_MIN, IV_MIN}; /* IV_MIN: not given, negatives are valid */
  char                            *err    = NULL;
  rdbx_db                         *d;
  SV                              *ret;

  if (n < 1) rdbx_croak(aTHX_ "at least one column family is required");

  /* Phase 1: everything that can croak */
  SAVEFREEPV(names = (const char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(cfstrs = (const char **)safemalloc(n * sizeof(char *)));
  for (i = 0; i < n; i++) {
    SV **name = av_fetch(cfnames, i, 0);
    SV **str  = av_fetch(cfopts, i, 0);
    names[i]  = rdbx_name(aTHX_ name ? *name : NULL, "column family name");
    cfstrs[i] = str && SvOK(*str) ? rdbx_str(aTHX_ *str, "column family options") : "";
    rdbx_check_comparator(aTHX_ cfstrs[i]);
  }
  rdbx_check_comparator(aTHX_ dbopts);
  if (txnopts) {
    for (i = 0; i < 4; i++) {
      SV **v = av_fetch(txnopts, i, 0);
      if (v) txn[i] = rdbx_int(aTHX_ *v, "transaction_db_options value");
    }
  }

  rdbx_env_check(aTHX);

  /* Phase 2: native objects, errors are thrown after cleanup */
  opts = rdbx_options(NULL, dbopts, &err);
  if (err) rdbx_throw(aTHX_ err);
  rdbx_env_started = 1;
  if (statistics) rocksdb_options_enable_statistics(opts);

  Newxz(cfo, n, rocksdb_options_t *);
  Newxz(handles, n, rocksdb_column_family_handle_t *);
  for (i = 0; i < n && !err; i++) cfo[i] = rdbx_options(opts, cfstrs[i], &err);

  Newxz(d, 1, rdbx_db);
  d->kind = kind;
  d->mode = mode;
  d->ttl  = ttl;
  d->pid  = rdbx_getpid();

  for (i = 0; i < n && !err; i++)
    if (rocksdb_options_get_inplace_update_support(cfo[i])) d->no_snapshots = 1;

  if (!err) {
    const rocksdb_options_t *const *co = (const rocksdb_options_t *const *)cfo;
    if (kind == RDBX_PESSIMISTIC) {
      tdbo = rocksdb_transactiondb_options_create();
      if (txn[0] != IV_MIN) rocksdb_transactiondb_options_set_transaction_lock_timeout(tdbo, (int64_t)txn[0]);
      if (txn[1] != IV_MIN) rocksdb_transactiondb_options_set_default_lock_timeout(tdbo, (int64_t)txn[1]);
      if (txn[2] != IV_MIN) rocksdb_transactiondb_options_set_max_num_locks(tdbo, (int64_t)txn[2]);
      if (txn[3] != IV_MIN) rocksdb_transactiondb_options_set_num_stripes(tdbo, (size_t)txn[3]);
      d->tdb = rocksdb_transactiondb_open_column_families(opts, tdbo, path, n, names, co, handles, &err);
      if (d->tdb) d->db = rocksdb_transactiondb_get_base_db(d->tdb);
      rocksdb_transactiondb_options_destroy(tdbo);
    }
    else if (kind == RDBX_OPTIMISTIC) {
      d->odb = rocksdb_optimistictransactiondb_open_column_families(opts, path, n, names, co, handles, &err);
      if (d->odb) d->db = rocksdb_optimistictransactiondb_get_base_db(d->odb);
    }
    else if (mode == RDBX_READ_ONLY) {
      d->db = rocksdb_open_for_read_only_column_families(opts, path, n, names, co, handles, 0, &err);
    }
    else if (mode == RDBX_SECONDARY) {
      d->db = rocksdb_open_as_secondary_column_families(opts, path, secondary, n, names, co, handles, &err);
    }
    else if (ttl >= 0) {
      Newx(ttls, n, int);
      for (i = 0; i < n; i++) ttls[i] = ttl;
      d->db = rocksdb_open_column_families_with_ttl(opts, path, n, names, co, handles, ttls, &err);
      Safefree(ttls);
    }
    else {
      d->db = rocksdb_open_column_families(opts, path, n, names, co, handles, &err);
    }
  }

  for (i = 0; i < n; i++)
    if (cfo[i]) rocksdb_options_destroy(cfo[i]);
  Safefree(cfo);

  if (err) {
    Safefree(handles);
    Safefree(d);
    rocksdb_options_destroy(opts);
    rdbx_throw(aTHX_ err);
  }

  /* RocksDB does this for the column families it opens, but not for those created later. Without memtable history,
   * commits fail with TryAgain whenever a flush happens during the transaction. */
  if (kind == RDBX_OPTIMISTIC && rocksdb_options_get_max_write_buffer_size_to_maintain(opts) == 0)
    rocksdb_options_set_max_write_buffer_size_to_maintain(opts, -1);

  d->options      = opts;
  d->merge_base   = rdbx_names_merge(dbopts, 0);
  d->reverse_base = rdbx_names_reverse(dbopts, 0);
  for (i = 0; i < n; i++) rdbx_add_cf(aTHX_ d, names[i], handles[i], cfstrs[i]);
  Safefree(handles);

  ret = rdbx_new_handle(aTHX_ d, 0);
  return ret;
}

SV *rdbx_list_column_families(pTHX_ const char *path, const char *optstr) {
  char              *err = NULL;
  rocksdb_options_t *opts;
  char             **list;
  size_t             len = 0, i;
  AV                *av;

  opts = rdbx_options(NULL, optstr, &err);
  if (err) rdbx_throw(aTHX_ err);
  list = rocksdb_list_column_families(opts, path, &len, &err);
  rocksdb_options_destroy(opts);
  if (err) {
    /* RocksDB returns an allocated (empty) list even on failure */
    if (list) rocksdb_list_column_families_destroy(list, len);
    rdbx_throw(aTHX_ err);
  }

  av = newAV();
  for (i = 0; i < len; i++) av_push(av, newSVpv(list[i], 0));
  rocksdb_list_column_families_destroy(list, len);
  return newRV_noinc((SV *)av);
}

/* destroy and repair, which both start the background threads */
static void rdbx_offline(pTHX_ const char *path, const char *optstr,
                         void (*run)(const rocksdb_options_t *, const char *, char **)) {
  char              *err  = NULL;
  rocksdb_options_t *opts = rdbx_options(NULL, optstr, &err);
  if (err) rdbx_throw(aTHX_ err);
  rdbx_env_started = 1;
  run(opts, path, &err);
  rocksdb_options_destroy(opts);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_destroy_db(pTHX_ const char *path, const char *optstr) {
  rdbx_offline(aTHX_ path, optstr, rocksdb_destroy_db);
}

void rdbx_repair_db(pTHX_ const char *path, const char *optstr) {
  rdbx_offline(aTHX_ path, optstr, rocksdb_repair_db);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Reading and writing (shared by the database and its column families)
 * --------------------------------------------------------------------------------------------------------------- */

static SV *rdbx_pinned_sv(pTHX_ rocksdb_pinnableslice_t *p) {
  size_t      len;
  const char *val;
  SV         *sv;
  if (!p) return &PL_sv_undef;
  val = rocksdb_pinnableslice_value(p, &len);
  sv  = val ? newSVpvn(val, len) : &PL_sv_undef;
  rocksdb_pinnableslice_destroy(p);
  return sv;
}

SV *rdbx_get(pTHX_ rdbx_handle *h, SV *key, SV *opts) {
  STRLEN                   klen;
  const char              *k  = rdbx_bytes(aTHX_ key, &klen, "key");
  rocksdb_column_family_handle_t *cf;
  rdbx_ro                  ro;
  rocksdb_readoptions_t   *r;
  rocksdb_pinnableslice_t *p;
  char                    *err = NULL;

  rdbx_ro_parse(aTHX_ opts, &ro, h->d, 0);
  cf = rdbx_cf(aTHX_ h);
  r = rdbx_ro_build(&ro);
  p = rocksdb_get_pinned_cf(h->d->db, r, cf, k, klen, &err);
  rocksdb_readoptions_destroy(r);
  if (err) rdbx_throw(aTHX_ err);
  return rdbx_pinned_sv(aTHX_ p);
}

void rdbx_write_op(pTHX_ rdbx_handle *h, int op, SV *key, SV *value, SV *opts) {
  STRLEN                  klen, vlen = 0;
  const char             *k = rdbx_bytes(aTHX_ key, &klen, "key"), *v = NULL;
  rocksdb_column_family_handle_t *cf;
  rdbx_db                *d = h->d;
  rdbx_wo                 wo;
  rocksdb_writeoptions_t *w;
  char                   *err = NULL;

  if (op == RDBX_OP_PUT || op == RDBX_OP_MERGE) v = rdbx_bytes(aTHX_ value, &vlen, "value");
  rdbx_check_size(aTHX_ klen, vlen);
  rdbx_wo_parse(aTHX_ opts, &wo);
  rdbx_check_writable(aTHX_ d);
  cf = rdbx_cf(aTHX_ h);
  if (op == RDBX_OP_MERGE) rdbx_check_merge(aTHX_ d, h->idx);
  if (op == RDBX_OP_SINGLE_DELETE) rdbx_check_not_pessimistic(aTHX_ d, "single_delete");

  w = rdbx_wo_build(&wo);
  if (d->kind == RDBX_PESSIMISTIC) {
    if (op == RDBX_OP_PUT) rocksdb_transactiondb_put_cf(d->tdb, w, cf, k, klen, v, vlen, &err);
    else if (op == RDBX_OP_MERGE) rocksdb_transactiondb_merge_cf(d->tdb, w, cf, k, klen, v, vlen, &err);
    else rocksdb_transactiondb_delete_cf(d->tdb, w, cf, k, klen, &err);
  }
  else {
    if (op == RDBX_OP_PUT) rocksdb_put_cf(d->db, w, cf, k, klen, v, vlen, &err);
    else if (op == RDBX_OP_MERGE) rocksdb_merge_cf(d->db, w, cf, k, klen, v, vlen, &err);
    else if (op == RDBX_OP_DELETE) rocksdb_delete_cf(d->db, w, cf, k, klen, &err);
    else rocksdb_singledelete_cf(d->db, w, cf, k, klen, &err);
  }
  rocksdb_writeoptions_destroy(w);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_delete_range(pTHX_ rdbx_handle *h, SV *start, SV *limit, SV *opts) {
  STRLEN                  slen, llen;
  const char             *s = rdbx_bytes(aTHX_ start, &slen, "start key");
  const char             *l = rdbx_bytes(aTHX_ limit, &llen, "limit key");
  rocksdb_column_family_handle_t *cf;
  rdbx_wo                 wo;
  rocksdb_writeoptions_t *w;
  char                   *err = NULL;

  rdbx_check_size(aTHX_ slen, llen);
  rdbx_wo_parse(aTHX_ opts, &wo);
  rdbx_check_writable(aTHX_ h->d);
  rdbx_check_no_transactions(aTHX_ h->d, "delete_range");
  cf = rdbx_cf(aTHX_ h);
  rdbx_check_order(aTHX_ h->d, h->idx, rdbx_range_order(s, slen, l, llen));

  w = rdbx_wo_build(&wo);
  rocksdb_delete_range_cf(h->d->db, w, cf, s, slen, l, llen, &err);
  rocksdb_writeoptions_destroy(w);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_multi_get(pTHX_ rdbx_handle *h, SV *keys, SV *opts) {
  rocksdb_column_family_handle_t  *cf;
  AV                              *in, *out;
  SSize_t                          n, i;
  const char                     **k;
  size_t                          *klen, *vlen;
  char                           **vals, **errs;
  const rocksdb_column_family_handle_t **cfs;
  rdbx_ro                          ro;
  rocksdb_readoptions_t           *r;
  char                            *err = NULL;

  if (!keys || !SvROK(keys) || SvTYPE(SvRV(keys)) != SVt_PVAV)
    rdbx_croak(aTHX_ "multi_get expects an array reference of keys");
  rdbx_keep(aTHX_ keys);
  in = (AV *)SvRV(keys);
  n  = av_len(in) + 1;

  SAVEFREEPV(k =(const char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(klen = (size_t *)safemalloc(n * sizeof(size_t)));
  SAVEFREEPV(vlen = (size_t *)safemalloc(n * sizeof(size_t)));
  SAVEFREEPV(vals = (char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(errs = (char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(cfs = (const rocksdb_column_family_handle_t **)safemalloc(n * sizeof(void *)));
  for (i = 0; i < n; i++) {
    SV   **e = av_fetch(in, i, 0);
    STRLEN len;
    k[i]    = rdbx_bytes(aTHX_ e ? *e : NULL, &len, "key");
    klen[i] = len;
  }
  rdbx_ro_parse(aTHX_ opts, &ro, h->d, 0); /* after the keys, whose Perl code could release the snapshot */
  cf = rdbx_cf(aTHX_ h);

  out = newAV();
  sv_2mortal((SV *)out);
  if (n == 0) return newRV_inc((SV *)out);

  for (i = 0; i < n; i++) cfs[i] = cf;
  r = rdbx_ro_build(&ro);
  rocksdb_multi_get_cf(h->d->db, r, cfs, (size_t)n, k, klen, vals, vlen, errs);
  rocksdb_readoptions_destroy(r);

  av_extend(out, n - 1);
  for (i = 0; i < n; i++) {
    if (errs[i]) {
      if (!err) err = errs[i];
      else rocksdb_free(errs[i]);
    }
    if (vals[i]) {
      av_store(out, i, newSVpvn(vals[i], vlen[i]));
      rocksdb_free(vals[i]);
    }
    else {
      av_store(out, i, newSV(0));
    }
  }
  if (err) rdbx_throw(aTHX_ err);
  return newRV_inc((SV *)out);
}

int rdbx_key_may_exist(pTHX_ rdbx_handle *h, SV *key, SV *opts) {
  STRLEN                 klen;
  const char            *k  = rdbx_bytes(aTHX_ key, &klen, "key");
  rocksdb_column_family_handle_t *cf;
  rdbx_ro                ro;
  rocksdb_readoptions_t *r;
  unsigned char          may;

  rdbx_ro_parse(aTHX_ opts, &ro, h->d, 0);
  cf  = rdbx_cf(aTHX_ h);
  r   = rdbx_ro_build(&ro);
  may = rocksdb_key_may_exist_cf(h->d->db, r, cf, k, klen, NULL, NULL, NULL, 0, NULL); /* NULL: no value copy */
  rocksdb_readoptions_destroy(r);
  return may ? 1 : 0;
}

SV *rdbx_approximate_sizes(pTHX_ rdbx_handle *h, SV *ranges) {
  rocksdb_column_family_handle_t *cf;
  AV                             *in, *out;
  SSize_t                         n, i;
  const char                    **s, **l;
  size_t                         *slen, *llen;
  uint64_t                       *sizes;
  char                           *err = NULL;

  if (!ranges || !SvROK(ranges) || SvTYPE(SvRV(ranges)) != SVt_PVAV)
    rdbx_croak(aTHX_ "approximate_sizes expects an array reference of [start, limit] pairs");
  rdbx_keep(aTHX_ ranges);
  in = (AV *)SvRV(ranges);
  n  = av_len(in) + 1;

  SAVEFREEPV(s = (const char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(l = (const char **)safemalloc(n * sizeof(char *)));
  SAVEFREEPV(slen = (size_t *)safemalloc(n * sizeof(size_t)));
  SAVEFREEPV(llen = (size_t *)safemalloc(n * sizeof(size_t)));
  SAVEFREEPV(sizes = (uint64_t *)safemalloc(n * sizeof(uint64_t)));
  for (i = 0; i < n; i++) {
    SV   **e = av_fetch(in, i, 0);
    AV    *pair;
    SV   **a, **b;
    STRLEN len;
    if (!e || !SvROK(*e) || SvTYPE(SvRV(*e)) != SVt_PVAV)
      rdbx_croak(aTHX_ "approximate_sizes expects an array reference of [start, limit] pairs");
    rdbx_keep(aTHX_ *e);
    pair    = (AV *)SvRV(*e);
    a       = av_fetch(pair, 0, 0);
    s[i]    = rdbx_bytes(aTHX_ a ? *a : NULL, &len, "start key");
    slen[i] = len;
    b       = av_fetch(pair, 1, 0); /* not earlier, reading the start key can change the array */
    l[i]    = rdbx_bytes(aTHX_ b ? *b : NULL, &len, "limit key");
    llen[i] = len;
    /* RocksDB subtracts without checking, so the size of a reversed range would wrap around */
    rdbx_check_order(aTHX_ h->d, h->idx, rdbx_range_order(s[i], slen[i], l[i], llen[i]));
  }
  cf = rdbx_cf(aTHX_ h);

  out = newAV();
  sv_2mortal((SV *)out);
  if (n == 0) return newRV_inc((SV *)out);

  rocksdb_approximate_sizes_cf(h->d->db, cf, (int)n, s, slen, l, llen, sizes, &err);
  if (err) rdbx_throw(aTHX_ err);
  for (i = 0; i < n; i++) av_push(out, rdbx_u64(aTHX_ sizes[i]));
  return newRV_inc((SV *)out);
}

void rdbx_flush(pTHX_ rdbx_handle *h, SV *opts) {
  static const char *const names[] = {"wait", NULL};
  SV                      *s[2];
  rocksdb_column_family_handle_t *cf;
  rocksdb_flushoptions_t  *f;
  char                    *err = NULL;
  int                      wait;

  rdbx_opts(aTHX_ opts, names, s, "flush option");
  wait = rdbx_tri(aTHX_ s[0]) != 0; /* waits unless told not to */
  rdbx_check_writable(aTHX_ h->d);
  cf = rdbx_cf(aTHX_ h);
  f  = rocksdb_flushoptions_create();
  rocksdb_flushoptions_set_wait(f, (unsigned char)wait);
  rocksdb_flush_cf(h->d->db, f, cf, &err);
  rocksdb_flushoptions_destroy(f);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_compact_range(pTHX_ rdbx_handle *h, SV *start, SV *limit) {
  STRLEN      slen, llen;
  const char *s = rdbx_opt_bytes(aTHX_ start, &slen);
  const char *l = rdbx_opt_bytes(aTHX_ limit, &llen);
  rocksdb_column_family_handle_t *cf;
  rdbx_check_writable(aTHX_ h->d);
  cf = rdbx_cf(aTHX_ h);
  /* RocksDB does nothing for these, and its C API does not report it */
  if (s && l) rdbx_check_order(aTHX_ h->d, h->idx, rdbx_range_order(s, slen, l, llen));
  rocksdb_compact_range_cf(h->d->db, cf, s, slen, l, llen);
}

SV *rdbx_property(pTHX_ rdbx_handle *h, const char *name) {
  rocksdb_column_family_handle_t *cf = rdbx_cf(aTHX_ h);
  char                           *val = rocksdb_property_value_cf(h->d->db, cf, name);
  SV                             *sv;
  if (!val) return &PL_sv_undef;
  sv = newSVpv(val, 0);
  rocksdb_free(val);
  return sv;
}

SV *rdbx_property_int(pTHX_ rdbx_handle *h, const char *name) {
  rocksdb_column_family_handle_t *cf = rdbx_cf(aTHX_ h);
  uint64_t                        val = 0;
  if (rocksdb_property_int_cf(h->d->db, cf, name, &val) != 0) return &PL_sv_undef;
  return rdbx_u64(aTHX_ val);
}

void rdbx_ingest(pTHX_ rdbx_handle *h, SV *files, SV *opts) {
  static const char *const names[] = {"move_files",           "snapshot_consistency", "allow_global_seqno",
                                      "allow_blocking_flush", "ingest_behind",        NULL};
  SV                      *s[6];
  int                      t[5], i;
  rocksdb_column_family_handle_t      *cf;
  rocksdb_ingestexternalfileoptions_t *io;
  AV                      *av;
  SSize_t                  n;
  const char             **list;
  char                    *err = NULL;

  if (!files || !SvROK(files) || SvTYPE(SvRV(files)) != SVt_PVAV)
    rdbx_croak(aTHX_ "ingest expects an array reference of file names");
  rdbx_keep(aTHX_ files);
  av = (AV *)SvRV(files);
  n  = av_len(av) + 1;
  if (n == 0) rdbx_croak(aTHX_ "ingest needs at least one file");
  SAVEFREEPV(list = (const char **)safemalloc(n * sizeof(char *)));
  for (i = 0; i < n; i++) {
    SV **e  = av_fetch(av, i, 0);
    list[i] = rdbx_str(aTHX_ e ? *e : &PL_sv_undef, "file name");
  }
  rdbx_opts(aTHX_ opts, names, s, "ingest option");
  for (i = 0; i < 5; i++) t[i] = rdbx_tri(aTHX_ s[i]);

  rdbx_check_writable(aTHX_ h->d);
  rdbx_check_no_transactions(aTHX_ h->d, "ingest");
  /* TTL databases strip a timestamp from every value, which ingested files do not have */
  if (h->d->ttl >= 0) rdbx_croak(aTHX_ "ingest is not supported with ttl");
  cf = rdbx_cf(aTHX_ h);

  io = rocksdb_ingestexternalfileoptions_create();
  if (t[0] >= 0) rocksdb_ingestexternalfileoptions_set_move_files(io, (unsigned char)t[0]);
  if (t[1] >= 0) rocksdb_ingestexternalfileoptions_set_snapshot_consistency(io, (unsigned char)t[1]);
  if (t[2] >= 0) rocksdb_ingestexternalfileoptions_set_allow_global_seqno(io, (unsigned char)t[2]);
  if (t[3] >= 0) rocksdb_ingestexternalfileoptions_set_allow_blocking_flush(io, (unsigned char)t[3]);
  if (t[4] >= 0) rocksdb_ingestexternalfileoptions_set_ingest_behind(io, (unsigned char)t[4]);
  rocksdb_ingest_external_file_cf(h->d->db, cf, list, (size_t)n, io, &err);
  rocksdb_ingestexternalfileoptions_destroy(io);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_cf_name(pTHX_ rdbx_handle *h) {
  return newSVpv(h->d->families[h->idx].name, 0);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Database-only methods
 * --------------------------------------------------------------------------------------------------------------- */

void rdbx_write(pTHX_ rdbx_handle *h, rdbx_batch *b, SV *opts) {
  rdbx_db                *d = h->d;
  rdbx_wo                 wo;
  rocksdb_writeoptions_t *w;
  char                   *err = NULL;
  int                     i;

  rdbx_wo_parse(aTHX_ opts, &wo);
  rdbx_check_writable(aTHX_ d);
  /* Batches only store column family ids, which mean something else in another database */
  if (b->d && b->d != d) rdbx_croak(aTHX_ "write batch belongs to a different database");
  /* RocksDB skips single deletes in batches here: without taking locks, or without deleting anything */
  if (b->single_deletes) {
    rdbx_check_not_pessimistic(aTHX_ d, "single_delete");
    if (d->ttl >= 0) rdbx_croak(aTHX_ "single_delete in write batches is not supported with ttl");
  }
  if (b->default_merges) rdbx_check_merge(aTHX_ d, 0);
  rdbx_check_order(aTHX_ d, 0, b->default_ranges);
  /* Like merges without an operator, this would block all writes until the database is reopened */
  for (i = 0; i < b->nused; i++)
    if (b->used[i] && d->families[i].dropped)
      rdbx_croak(aTHX_ "write batch uses column family '%s', which has been dropped", d->families[i].name);
  w = rdbx_wo_build(&wo);
  /* Through the transaction database, which refuses batches it cannot handle (like range deletions) */
  if (d->kind == RDBX_PESSIMISTIC) rocksdb_transactiondb_write(d->tdb, w, b->b, &err);
  else if (d->kind == RDBX_OPTIMISTIC) rocksdb_optimistictransactiondb_write(d->odb, w, b->b, &err);
  else rocksdb_write(d->db, w, b->b, &err);
  rocksdb_writeoptions_destroy(w);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_snapshot(pTHX_ rdbx_handle *h) {
  rdbx_snap                *s;
  const rocksdb_snapshot_t *snap;
  rdbx_check(aTHX_ h->d);
  /* Secondary instances hand out snapshots, but their reads silently ignore them (a RocksDB TODO) */
  if (h->d->mode == RDBX_SECONDARY) rdbx_croak(aTHX_ "snapshots are not supported by secondary instances");
  rdbx_check_snapshots(aTHX_ h->d);
  if (!(snap = rocksdb_create_snapshot(h->d->db))) rdbx_croak(aTHX_ "snapshots are not supported by this database");
  Newxz(s, 1, rdbx_snap);
  s->refcnt = 1;
  s->d      = h->d;
  s->snap   = snap;
  rdbx_pin(h->d);
  return rdbx_wrap(aTHX_ s, RDBX_T_SNAP, CLASS_SNAP);
}

void rdbx_flush_wal(pTHX_ rdbx_handle *h, SV *sync) {
  char *err = NULL;
  int   on  = 0;
  if (sync) {
    SvGETMAGIC(sync);
    /* Not a hash of options like elsewhere, {sync => 0} would be true. Objects can be booleans. */
    if (SvROK(sync) && !sv_isobject(sync)) rdbx_croak(aTHX_ "flush_wal expects a boolean, not a reference");
    on = SvTRUE_nomg(sync) ? 1 : 0;
  }
  rdbx_check_writable(aTHX_ h->d);
  rocksdb_flush_wal(h->d->db, (unsigned char)on, &err);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_statistics(pTHX_ rdbx_handle *h) {
  char *str;
  SV   *sv;
  rdbx_check(aTHX_ h->d);
  str = rocksdb_options_statistics_get_string(h->d->options);
  if (!str) return &PL_sv_undef;
  sv = newSVpv(str, 0);
  rocksdb_free(str);
  return sv;
}

SV *rdbx_latest_sequence_number(pTHX_ rdbx_handle *h) {
  rdbx_check(aTHX_ h->d);
  return rdbx_u64(aTHX_ rocksdb_get_latest_sequence_number(h->d->db));
}

SV *rdbx_column_family(pTHX_ rdbx_handle *h, const char *name) {
  rdbx_db *d = h->d;
  int      i;
  rdbx_check(aTHX_ d);
  for (i = 0; i < d->ncf; i++)
    if (!d->families[i].dropped && strEQ(d->families[i].name, name)) return rdbx_new_handle(aTHX_ d, i);
  return &PL_sv_undef;
}

SV *rdbx_create_column_family(pTHX_ rdbx_handle *h, const char *name, const char *optstr) {
  rdbx_db                        *d   = h->d;
  char                           *err = NULL;
  rocksdb_options_t              *opts;
  rocksdb_column_family_handle_t *cf;
  int                             inplace;

  rdbx_check_writable(aTHX_ d);
  rdbx_check_comparator(aTHX_ optstr);
  opts = rdbx_options(d->options, optstr, &err);
  if (err) rdbx_throw(aTHX_ err);
  inplace = rocksdb_options_get_inplace_update_support(opts);
  if (inplace && d->kind == RDBX_OPTIMISTIC) {
    rocksdb_options_destroy(opts);
    rdbx_check_optimistic(aTHX_ inplace);
  }
  if (d->kind == RDBX_PESSIMISTIC) cf = rocksdb_transactiondb_create_column_family(d->tdb, opts, name, &err);
  else if (d->ttl >= 0) cf = rocksdb_create_column_family_with_ttl(d->db, opts, name, d->ttl, &err);
  else cf = rocksdb_create_column_family(d->db, opts, name, &err);
  rocksdb_options_destroy(opts);
  /* Before RocksDB 10 a failed create still returns a small wrapper whose inner pointer may be uninitialized, so
   * destroying it could crash. Leaking those few bytes on a failed create is the safe choice. */
  if (err) rdbx_throw(aTHX_ err);
  if (inplace) d->no_snapshots = 1;
  rdbx_add_cf(aTHX_ d, name, cf, optstr);
  return rdbx_new_handle(aTHX_ d, d->ncf - 1);
}

/* RocksDB before 11.2 uses the handle whenever an iterator seeks, so it stays until the last one is gone */
static void rdbx_free_dropped(rdbx_family *f) {
  if (!f->dropped || f->iters > 0) return;
  rocksdb_column_family_handle_destroy(f->cf);
  f->cf = NULL;
}

void rdbx_drop_column_family(pTHX_ rdbx_handle *h, rdbx_handle *cfh) {
  rdbx_db                        *d   = h->d;
  char                           *err = NULL;
  rocksdb_column_family_handle_t *cf;

  rdbx_check_writable(aTHX_ d);
  rdbx_check_not_pessimistic(aTHX_ d, "drop_column_family");
  if (cfh->d != d) rdbx_croak(aTHX_ "column family belongs to a different database");
  if (cfh->idx == 0) rdbx_croak(aTHX_ "the default column family cannot be dropped");
  cf = rdbx_cf(aTHX_ cfh);
  /* RocksDB only deletes the data once the handle is gone. Transaction iterators use handles too, but we do not
   * track which, so none may be open. */
  if (d->txn_iters > 0)
    rdbx_croak(aTHX_ "cannot drop column family, %d transaction iterator(s) still use the database", d->txn_iters);
  rocksdb_drop_column_family(d->db, cf, &err);
  if (err) rdbx_throw(aTHX_ err);
  d->families[cfh->idx].dropped = 1;
  rdbx_free_dropped(&d->families[cfh->idx]);
}

SV *rdbx_column_families(pTHX_ rdbx_handle *h) {
  rdbx_db *d  = h->d;
  AV      *av = newAV();
  int      i;
  for (i = 0; i < d->ncf; i++)
    if (!d->families[i].dropped) av_push(av, newSVpv(d->families[i].name, 0));
  return newRV_noinc((SV *)av);
}

void rdbx_try_catch_up_with_primary(pTHX_ rdbx_handle *h) {
  char *err = NULL;
  rdbx_check(aTHX_ h->d);
  if (h->d->mode != RDBX_SECONDARY) rdbx_croak(aTHX_ "try_catch_up_with_primary needs a secondary instance");
  rocksdb_try_catch_up_with_primary(h->d->db, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_checkpoint(pTHX_ rdbx_handle *h, const char *dir, SV *log_size_for_flush) {
  char                 *err  = NULL;
  uint64_t              size = rdbx_size(aTHX_ log_size_for_flush, "log_size_for_flush");
  rocksdb_checkpoint_t *cp;

  /* Copies made by read-only and secondary instances silently lack everything not flushed yet */
  rdbx_check_writable(aTHX_ h->d);
  cp = rocksdb_checkpoint_object_create(h->d->db, &err);
  if (err) rdbx_throw(aTHX_ err);
  rocksdb_checkpoint_create(cp, dir, size, &err);
  rocksdb_checkpoint_object_destroy(cp);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_begin_transaction(pTHX_ rdbx_handle *h, SV *opts) {
  static const char *const names[] = {"sync",         "disable_wal", "no_slowdown",     "low_pri", "set_snapshot",
                                      "lock_timeout", "expiration",  "deadlock_detect", NULL};
  rdbx_db                *d = h->d;
  SV                     *s[9];
  rdbx_wo                 wo;
  int                     set_snapshot, deadlock_detect;
  IV                      lock_timeout, expiration;
  rocksdb_writeoptions_t *w;
  rdbx_txn               *t;

  rdbx_opts(aTHX_ opts, names, s, "transaction option");
  wo.sync         = rdbx_tri(aTHX_ s[0]);
  wo.disable_wal  = rdbx_tri(aTHX_ s[1]);
  wo.no_slowdown  = rdbx_tri(aTHX_ s[2]);
  wo.low_pri      = rdbx_tri(aTHX_ s[3]);
  set_snapshot    = rdbx_tri(aTHX_ s[4]);
  lock_timeout    = rdbx_int(aTHX_ s[5], "lock_timeout");
  expiration      = rdbx_int(aTHX_ s[6], "expiration");
  deadlock_detect = rdbx_tri(aTHX_ s[7]);
  rdbx_check_writable(aTHX_ d);
  if (d->kind == RDBX_PLAIN) rdbx_croak(aTHX_ "transactions need a database opened with the transactions option");
  if (d->kind == RDBX_OPTIMISTIC && (lock_timeout != IV_MIN || expiration != IV_MIN || deadlock_detect >= 0))
    rdbx_croak(aTHX_ "lock_timeout, expiration and deadlock_detect only apply to pessimistic transactions");
  if (d->kind == RDBX_OPTIMISTIC) rdbx_check_optimistic(aTHX_ d->no_snapshots);
  if (set_snapshot > 0) rdbx_check_snapshots(aTHX_ d);

  Newxz(t, 1, rdbx_txn);
  t->refcnt = 1;
  t->d      = d;
  t->validates = d->kind == RDBX_PESSIMISTIC && set_snapshot > 0;
  w         = rdbx_wo_build(&wo);
  if (d->kind == RDBX_PESSIMISTIC) {
    rocksdb_transaction_options_t *to = rocksdb_transaction_options_create();
    if (set_snapshot >= 0) rocksdb_transaction_options_set_set_snapshot(to, (unsigned char)set_snapshot);
    if (lock_timeout != IV_MIN) rocksdb_transaction_options_set_lock_timeout(to, (int64_t)lock_timeout);
    if (expiration != IV_MIN) rocksdb_transaction_options_set_expiration(to, (int64_t)expiration);
    if (deadlock_detect >= 0) rocksdb_transaction_options_set_deadlock_detect(to, (unsigned char)deadlock_detect);
    t->txn = rocksdb_transaction_begin(d->tdb, w, to, NULL);
    rocksdb_transaction_options_destroy(to);
  }
  else {
    rocksdb_optimistictransaction_options_t *to = rocksdb_optimistictransaction_options_create();
    if (set_snapshot >= 0) rocksdb_optimistictransaction_options_set_set_snapshot(to, (unsigned char)set_snapshot);
    t->txn = rocksdb_optimistictransaction_begin(d->odb, w, to, NULL);
    rocksdb_optimistictransaction_options_destroy(to);
  }
  rocksdb_writeoptions_destroy(w);
  rdbx_pin(d);
  return rdbx_wrap(aTHX_ t, RDBX_T_TXN, CLASS_TXN);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Snapshots
 * --------------------------------------------------------------------------------------------------------------- */

void rdbx_snap_free(pTHX_ rdbx_snap *s) {
  rdbx_db *d = s->d;
  if (--s->refcnt > 0) return;
  if (!s->released) {
    s->released = 1;
    if (!rdbx_forked(d) && !d->closed) rocksdb_release_snapshot(d->db, s->snap);
    rdbx_unpin(d);
  }
  Safefree(s);
}

void rdbx_snap_release(pTHX_ rdbx_snap *s) {
  if (s->released) return;
  rdbx_check(aTHX_ s->d);
  if (s->refcnt > 1) rdbx_croak(aTHX_ "cannot release snapshot, %d iterator(s) still use it", s->refcnt - 1);
  rocksdb_release_snapshot(s->d->db, s->snap);
  s->released = 1;
  rdbx_unpin(s->d);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Iterators
 * --------------------------------------------------------------------------------------------------------------- */

static SV *rdbx_new_iter(pTHX_ rdbx_db *d, rdbx_txn *t, rocksdb_column_family_handle_t *cf, int idx,
                         rdbx_ro *ro) {
  rdbx_iter *it;
  /* RocksDB would silently ignore the snapshot */
  if (ro->snap && ro->tailing > 0) rdbx_croak(aTHX_ "tailing iterators do not support snapshots");
  Newxz(it, 1, rdbx_iter);
  it->d     = d;
  it->idx   = idx;
  it->lower = ro->lower ? savepvn(ro->lower, ro->lower_len) : NULL;
  it->upper = ro->upper ? savepvn(ro->upper, ro->upper_len) : NULL;
  it->ro    = rdbx_ro_build(ro);
  if (it->lower) rocksdb_readoptions_set_iterate_lower_bound(it->ro, it->lower, ro->lower_len);
  if (it->upper) rocksdb_readoptions_set_iterate_upper_bound(it->ro, it->upper, ro->upper_len);
  if (ro->snap) {
    it->snap = ro->snap;
    it->snap->refcnt++;
  }
  if (t) {
    it->txn    = t;
    it->writes = t->writes;
    t->refcnt++;
    d->txn_iters++;
    it->it = rocksdb_transaction_create_iterator_cf(t->txn, it->ro, cf);
  }
  else {
    it->it = rocksdb_create_iterator_cf(d->db, it->ro, cf);
    d->families[idx].iters++;
  }
  rdbx_pin(d);
  return rdbx_wrap(aTHX_ it, RDBX_T_ITER, CLASS_ITER);
}

SV *rdbx_iterator(pTHX_ rdbx_handle *h, SV *opts) {
  rdbx_ro ro;
  rdbx_ro_parse(aTHX_ opts, &ro, h->d, 0);
  return rdbx_new_iter(aTHX_ h->d, NULL, rdbx_cf(aTHX_ h), h->idx, &ro);
}

void rdbx_iter_free(pTHX_ rdbx_iter *it) {
  rdbx_db *d = it->d;
  if (!rdbx_forked(d)) {
    rocksdb_iter_destroy(it->it);
    rocksdb_readoptions_destroy(it->ro);
    if (!it->txn) {
      d->families[it->idx].iters--;
      rdbx_free_dropped(&d->families[it->idx]);
    }
  }
  Safefree(it->lower);
  Safefree(it->upper);
  if (it->snap) rdbx_snap_free(aTHX_ it->snap);
  if (it->txn) {
    rdbx_txn_free(aTHX_ it->txn);
    d->txn_iters--;
  }
  Safefree(it);
  rdbx_unpin(d);
}

static void rdbx_iter_check(pTHX_ rdbx_iter *it) {
  if (rdbx_forked(it->d)) rdbx_croak(aTHX_ "iterator was created in another process, reopen it after fork");
}

/* After every move */
static void rdbx_iter_status(pTHX_ rdbx_iter *it) {
  char *err = NULL;
  if (it->txn) it->writes = it->txn->writes;
  rocksdb_iter_get_error(it->it, &err);
  if (err) rdbx_throw(aTHX_ err);
}

int rdbx_iter_valid(pTHX_ rdbx_iter *it) {
  rdbx_iter_check(aTHX_ it);
  return rocksdb_iter_valid(it->it) ? 1 : 0;
}

static void rdbx_iter_seek_with(pTHX_ rdbx_iter *it, SV *key, void (*seek)(rocksdb_iterator_t *, const char *, size_t)) {
  STRLEN      klen;
  const char *k = rdbx_bytes(aTHX_ key, &klen, "key");
  rdbx_iter_check(aTHX_ it);
  seek(it->it, k, klen);
  rdbx_iter_status(aTHX_ it);
}

/* Writes to the transaction since the last move leave RocksDB's iterator half updated: it can return old values, miss
 * new keys or even move in the wrong direction. Seeking to the current key again fixes that. Returns false if that key
 * has been deleted, the iterator is then already on its neighbour. */
static int rdbx_iter_reseek(pTHX_ rdbx_iter *it, int forward) {
  size_t      len;
  const char *k   = rocksdb_iter_key(it->it, &len);
  SV         *key = sv_2mortal(newSVpvn(k, len));
  if (forward) rocksdb_iter_seek(it->it, SvPVX(key), SvCUR(key));
  else rocksdb_iter_seek_for_prev(it->it, SvPVX(key), SvCUR(key));
  if (!rocksdb_iter_valid(it->it)) return 0;
  k = rocksdb_iter_key(it->it, &len);
  return len == SvCUR(key) && memEQ(k, SvPVX(key), len);
}

static void rdbx_iter_move(pTHX_ rdbx_iter *it, void (*move)(rocksdb_iterator_t *)) {
  rdbx_iter_check(aTHX_ it);
  move(it->it);
  rdbx_iter_status(aTHX_ it);
}

static void rdbx_iter_step(pTHX_ rdbx_iter *it, int forward) {
  rdbx_iter_check(aTHX_ it);
  if (!rocksdb_iter_valid(it->it)) rdbx_croak(aTHX_ "iterator is not positioned on an entry");
  if (!it->txn || it->writes == it->txn->writes || rdbx_iter_reseek(aTHX_ it, forward)) {
    if (forward) rocksdb_iter_next(it->it);
    else rocksdb_iter_prev(it->it);
  }
  rdbx_iter_status(aTHX_ it);
}

void rdbx_iter_seek(pTHX_ rdbx_iter *it, SV *key) {
  rdbx_iter_seek_with(aTHX_ it, key, rocksdb_iter_seek);
}

void rdbx_iter_seek_for_prev(pTHX_ rdbx_iter *it, SV *key) {
  rdbx_iter_seek_with(aTHX_ it, key, rocksdb_iter_seek_for_prev);
}

void rdbx_iter_seek_to_first(pTHX_ rdbx_iter *it) {
  rdbx_iter_move(aTHX_ it, rocksdb_iter_seek_to_first);
}

void rdbx_iter_seek_to_last(pTHX_ rdbx_iter *it) {
  rdbx_iter_move(aTHX_ it, rocksdb_iter_seek_to_last);
}

void rdbx_iter_next(pTHX_ rdbx_iter *it) {
  rdbx_iter_step(aTHX_ it, 1);
}

void rdbx_iter_prev(pTHX_ rdbx_iter *it) {
  rdbx_iter_step(aTHX_ it, 0);
}

SV *rdbx_iter_key(pTHX_ rdbx_iter *it) {
  size_t      len;
  const char *k;
  rdbx_iter_check(aTHX_ it);
  if (!rocksdb_iter_valid(it->it)) return &PL_sv_undef;
  k = rocksdb_iter_key(it->it, &len);
  return newSVpvn(k, len);
}

SV *rdbx_iter_value(pTHX_ rdbx_iter *it) {
  size_t      len;
  const char *v;
  rdbx_iter_check(aTHX_ it);
  if (!rocksdb_iter_valid(it->it)) return &PL_sv_undef;
  /* The value may be in the transaction's write buffer, which writes can reallocate */
  if (it->txn && it->writes != it->txn->writes)
    rdbx_croak(aTHX_ "transaction was written to, read the value before writing or move the iterator");
  v = rocksdb_iter_value(it->it, &len);
  /* RocksDB subtracts the size of the timestamp without checking, so the length of shorter values wraps around */
  if (it->d->ttl >= 0 && len > SIZE_MAX - 4)
    rdbx_throw_msg(aTHX_ "Corruption: value is shorter than its ttl timestamp");
  return newSVpvn(v, len);
}

void rdbx_iter_refresh(pTHX_ rdbx_iter *it) {
  char *err = NULL;
  rdbx_iter_check(aTHX_ it);
  if (it->snap || it->txn) rdbx_croak(aTHX_ "only iterators without a snapshot or transaction can be refreshed");
  if (it->d->families[it->idx].dropped)
    rdbx_croak(aTHX_ "column family '%s' has been dropped", it->d->families[it->idx].name);
  rocksdb_iter_refresh(it->it, &err);
  if (err) rdbx_throw(aTHX_ err);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Transactions
 * --------------------------------------------------------------------------------------------------------------- */

/* A finished transaction has already released everything, and its database may be gone. */
void rdbx_txn_free(pTHX_ rdbx_txn *t) {
  rdbx_db *d = t->d;
  if (--t->refcnt > 0) return;
  if (!t->done) {
    if (!rdbx_forked(d)) rocksdb_transaction_destroy(t->txn); /* rolls back */
    rdbx_unpin(d);
  }
  Safefree(t);
}

static void rdbx_txn_check(pTHX_ rdbx_txn *t) {
  if (t->done) rdbx_croak(aTHX_ "transaction has already been committed or rolled back");
  rdbx_check(aTHX_ t->d);
}

/* Of a transaction's column_family option, 0 is the default column family */
static int rdbx_cf_idx(pTHX_ SV *sv) {
  return sv && SvOK(sv) ? ((rdbx_handle *)rdbx_unwrap(aTHX_ sv, RDBX_T_HANDLE, "column_family"))->idx : 0;
}

/* With set_snapshot, pessimistic transactions look for newer versions of every key they lock. Once those are no longer
 * in memory, RocksDB crashes when it finds a merge. */
static void rdbx_check_validate(pTHX_ rdbx_txn *t, SV *cf) {
  if (t->validates && t->d->families[rdbx_cf_idx(aTHX_ cf)].merges)
    rdbx_croak(aTHX_ "pessimistic transactions with set_snapshot are not supported with a merge_operator");
}

SV *rdbx_txn_get(pTHX_ rdbx_txn *t, SV *key, SV *opts, int for_update) {
  STRLEN                   klen;
  const char              *k = rdbx_bytes(aTHX_ key, &klen, "key");
  rdbx_ro                  ro;
  rocksdb_column_family_handle_t *cf;
  rocksdb_readoptions_t   *r;
  rocksdb_pinnableslice_t *p;
  char                    *err = NULL;

  rdbx_ro_parse(aTHX_ opts, &ro, t->d, 1);
  rdbx_txn_check(aTHX_ t);
  if (!for_update && ro.exclusive >= 0) rdbx_croak(aTHX_ "exclusive only applies to get_for_update");
  cf = rdbx_cf_opt(aTHX_ ro.column_family, t->d);
  if (for_update) rdbx_check_validate(aTHX_ t, ro.column_family);
  r  = rdbx_ro_build(&ro);
  if (for_update)
    p = rocksdb_transaction_get_pinned_for_update_cf(t->txn, r, cf, k, klen, ro.exclusive != 0, &err);
  else p = rocksdb_transaction_get_pinned_cf(t->txn, r, cf, k, klen, &err);
  rocksdb_readoptions_destroy(r);
  if (err) rdbx_throw(aTHX_ err);
  return rdbx_pinned_sv(aTHX_ p);
}

static const char *const rdbx_cf_names[] = {"column_family", NULL};

void rdbx_txn_write(pTHX_ rdbx_txn *t, int op, SV *key, SV *value, SV *opts) {
  STRLEN      klen, vlen = 0;
  const char *k = rdbx_bytes(aTHX_ key, &klen, "key"), *v = NULL;
  SV         *s[2];
  rocksdb_column_family_handle_t *cf;
  char       *err = NULL;

  if (op != RDBX_OP_DELETE) v = rdbx_bytes(aTHX_ value, &vlen, "value");
  rdbx_check_size(aTHX_ klen, vlen);
  rdbx_opts(aTHX_ opts, rdbx_cf_names, s, "option");
  rdbx_txn_check(aTHX_ t);
  cf = rdbx_cf_opt(aTHX_ s[0], t->d);
  if (op == RDBX_OP_MERGE) rdbx_check_merge(aTHX_ t->d, rdbx_cf_idx(aTHX_ s[0]));
  rdbx_check_validate(aTHX_ t, s[0]);
  t->writes++;
  if (op == RDBX_OP_PUT) rocksdb_transaction_put_cf(t->txn, cf, k, klen, v, vlen, &err);
  else if (op == RDBX_OP_MERGE) rocksdb_transaction_merge_cf(t->txn, cf, k, klen, v, vlen, &err);
  else rocksdb_transaction_delete_cf(t->txn, cf, k, klen, &err);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_txn_iterator(pTHX_ rdbx_txn *t, SV *opts) {
  rdbx_ro                         ro;
  rocksdb_column_family_handle_t *cf;
  rdbx_ro_parse(aTHX_ opts, &ro, t->d, 1);
  rdbx_txn_check(aTHX_ t);
  if (ro.exclusive >= 0) rdbx_croak(aTHX_ "exclusive only applies to get_for_update");
  /* RocksDB ignores it for the transaction's own writes, so some keys with other prefixes would be returned */
  if (ro.prefix_same_as_start > 0)
    rdbx_croak(aTHX_ "prefix_same_as_start is not supported with transactions, use iterate_upper_bound");
  cf = rdbx_cf_opt(aTHX_ ro.column_family, t->d);
  return rdbx_new_iter(aTHX_ t->d, t, cf, 0, &ro);
}

static void rdbx_txn_finish(pTHX_ rdbx_txn *t, int commit) {
  char *err = NULL;
  rdbx_txn_check(aTHX_ t);
  if (t->refcnt > 1)
    rdbx_croak(aTHX_ "cannot %s transaction, %d iterator(s) still use it", commit ? "commit" : "roll back",
          t->refcnt - 1);
  if (commit) rocksdb_transaction_commit(t->txn, &err);
  else rocksdb_transaction_rollback(t->txn, &err);
  if (err) rdbx_throw(aTHX_ err); /* a failed commit can be retried or rolled back */
  /* Like a released snapshot, a finished transaction no longer keeps the database from closing */
  rocksdb_transaction_destroy(t->txn);
  t->txn  = NULL;
  t->done = 1;
  rdbx_unpin(t->d);
}

void rdbx_txn_commit(pTHX_ rdbx_txn *t) {
  rdbx_txn_finish(aTHX_ t, 1);
}

void rdbx_txn_rollback(pTHX_ rdbx_txn *t) {
  rdbx_txn_finish(aTHX_ t, 0);
}

void rdbx_txn_set_savepoint(pTHX_ rdbx_txn *t) {
  rdbx_txn_check(aTHX_ t);
  rocksdb_transaction_set_savepoint(t->txn);
}

void rdbx_txn_rollback_to_savepoint(pTHX_ rdbx_txn *t) {
  char *err = NULL;
  rdbx_txn_check(aTHX_ t);
  /* RocksDB rebuilds the transaction's index here, which would leave open iterators pointing at freed memory */
  if (t->refcnt > 1) rdbx_croak(aTHX_ "cannot roll back to savepoint, %d iterator(s) still use it", t->refcnt - 1);
  rocksdb_transaction_rollback_to_savepoint(t->txn, &err);
  if (err) rdbx_throw(aTHX_ err);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Write batches (bound to a database, and holding a reference on it, once a column family is used)
 * --------------------------------------------------------------------------------------------------------------- */

SV *rdbx_batch_new(pTHX_ SV *data) {
  rdbx_batch *b;
  STRLEN      len;
  const char *rep = rdbx_opt_bytes(aTHX_ data, &len);
  /* RocksDB asserts on shorter input: 8 bytes sequence number + 4 bytes count */
  if (rep && len < 12) rdbx_croak(aTHX_ "write batch data is too short");
  Newxz(b, 1, rdbx_batch);
  b->b = rep ? rocksdb_writebatch_create_from(rep, len) : rocksdb_writebatch_create();
  return rdbx_wrap(aTHX_ b, RDBX_T_BATCH, CLASS_BATCH);
}

static void rdbx_batch_unbind(rdbx_batch *b) {
  if (b->d) rdbx_db_dec(b->d);
  b->d = NULL;
  Safefree(b->used);
  b->used  = NULL;
  b->nused = 0;
}

void rdbx_batch_free(pTHX_ rdbx_batch *b) {
  rocksdb_writebatch_destroy(b->b);
  rdbx_batch_unbind(b);
  Safefree(b);
}

static rocksdb_column_family_handle_t *rdbx_batch_cf(pTHX_ rdbx_batch *b, int op, int order, SV *opts) {
  SV                             *s[2];
  rdbx_handle                    *h;
  rocksdb_column_family_handle_t *cf;
  rdbx_opts(aTHX_ opts, rdbx_cf_names, s, "option");
  if (!s[0] || !SvOK(s[0])) {
    if (op == RDBX_OP_MERGE) b->default_merges = 1;
    b->default_ranges |= order;
    return NULL;
  }
  h  = (rdbx_handle *)rdbx_unwrap(aTHX_ s[0], RDBX_T_HANDLE, "column_family");
  cf = rdbx_cf(aTHX_ h);
  if (b->d && b->d != h->d) rdbx_croak(aTHX_ "column_family belongs to a different database than the batch");
  if (op == RDBX_OP_MERGE) rdbx_check_merge(aTHX_ h->d, h->idx);
  rdbx_check_order(aTHX_ h->d, h->idx, order);
  if (!b->d) {
    b->d = h->d;
    b->d->refcnt++;
  }
  if (h->idx >= b->nused) {
    Renew(b->used, h->idx + 1, char);
    Zero(b->used + b->nused, h->idx + 1 - b->nused, char);
    b->nused = h->idx + 1;
  }
  b->used[h->idx] = 1;
  return cf;
}

void rdbx_batch_op(pTHX_ rdbx_batch *b, int op, SV *key, SV *value, SV *opts) {
  int         range = op == RDBX_OP_DELETE_RANGE;
  STRLEN      klen, vlen = 0;
  const char *k = rdbx_bytes(aTHX_ key, &klen, range ? "start key" : "key"), *v = NULL;
  rocksdb_column_family_handle_t *cf;
  if (op != RDBX_OP_DELETE && op != RDBX_OP_SINGLE_DELETE)
    v = rdbx_bytes(aTHX_ value, &vlen, range ? "limit key" : "value");
  rdbx_check_size(aTHX_ klen, vlen);
  cf = rdbx_batch_cf(aTHX_ b, op, range ? rdbx_range_order(k, klen, v, vlen) : 0, opts);

  if (op == RDBX_OP_PUT) {
    if (cf) rocksdb_writebatch_put_cf(b->b, cf, k, klen, v, vlen);
    else rocksdb_writebatch_put(b->b, k, klen, v, vlen);
  }
  else if (op == RDBX_OP_MERGE) {
    if (cf) rocksdb_writebatch_merge_cf(b->b, cf, k, klen, v, vlen);
    else rocksdb_writebatch_merge(b->b, k, klen, v, vlen);
  }
  else if (op == RDBX_OP_DELETE) {
    if (cf) rocksdb_writebatch_delete_cf(b->b, cf, k, klen);
    else rocksdb_writebatch_delete(b->b, k, klen);
  }
  else if (op == RDBX_OP_SINGLE_DELETE) {
    b->single_deletes = 1;
    if (cf) rocksdb_writebatch_singledelete_cf(b->b, cf, k, klen);
    else rocksdb_writebatch_singledelete(b->b, k, klen);
  }
  else {
    if (cf) rocksdb_writebatch_delete_range_cf(b->b, cf, k, klen, v, vlen);
    else rocksdb_writebatch_delete_range(b->b, k, klen, v, vlen);
  }
}

int rdbx_batch_count(pTHX_ rdbx_batch *b) {
  return rocksdb_writebatch_count(b->b);
}

void rdbx_batch_clear(pTHX_ rdbx_batch *b) {
  rocksdb_writebatch_clear(b->b);
  b->single_deletes = 0;
  b->default_merges = 0;
  b->default_ranges = 0;
  rdbx_batch_unbind(b);
}

SV *rdbx_batch_data(pTHX_ rdbx_batch *b) {
  size_t      len;
  const char *rep = rocksdb_writebatch_data(b->b, &len);
  return newSVpvn(rep, len);
}

/* ------------------------------------------------------------------------------------------------------------------
 * Backups
 * --------------------------------------------------------------------------------------------------------------- */

SV *rdbx_backup_open(pTHX_ const char *dir) {
  char              *err  = NULL;
  rocksdb_options_t *opts = rocksdb_options_create();
  rdbx_backup       *b;
  rocksdb_backup_engine_t *be = rocksdb_backup_engine_open(opts, dir, &err);
  rocksdb_options_destroy(opts);
  if (err) rdbx_throw(aTHX_ err);
  Newxz(b, 1, rdbx_backup);
  b->pid = rdbx_getpid();
  b->be  = be;
  return rdbx_wrap(aTHX_ b, RDBX_T_BACKUP, CLASS_BACKUP);
}

void rdbx_backup_free(pTHX_ rdbx_backup *b) {
  if (rdbx_getpid() == b->pid) rocksdb_backup_engine_close(b->be);
  Safefree(b);
}

static void rdbx_backup_check(pTHX_ rdbx_backup *b) {
  if (rdbx_getpid() != b->pid) rdbx_croak(aTHX_ "backup engine was opened in another process, reopen it after fork");
}

void rdbx_backup_create(pTHX_ rdbx_backup *b, rdbx_handle *h, int flush) {
  char *err = NULL;
  rdbx_backup_check(aTHX_ b);
  rdbx_check_writable(aTHX_ h->d); /* see rdbx_checkpoint */
  rocksdb_backup_engine_create_new_backup_flush(b->be, h->d->db, (unsigned char)flush, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_backup_purge(pTHX_ rdbx_backup *b, UV keep) {
  char *err = NULL;
  rdbx_backup_check(aTHX_ b);
  rocksdb_backup_engine_purge_old_backups(b->be, (uint32_t)keep, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_backup_verify(pTHX_ rdbx_backup *b, UV id) {
  char *err = NULL;
  rdbx_backup_check(aTHX_ b);
  rocksdb_backup_engine_verify_backup(b->be, (uint32_t)id, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_backup_restore(pTHX_ rdbx_backup *b, SV *id, const char *db_dir, const char *wal_dir, int keep_log_files) {
  char                      *err = NULL;
  int                        latest = !id || !SvOK(id);
  uint32_t                   bid    = latest ? 0 : (uint32_t)SvUV(id);
  rocksdb_restore_options_t *ro;

  rdbx_backup_check(aTHX_ b);
  ro = rocksdb_restore_options_create();
  rocksdb_restore_options_set_keep_log_files(ro, keep_log_files);
  if (latest) rocksdb_backup_engine_restore_db_from_latest_backup(b->be, db_dir, wal_dir, ro, &err);
  else rocksdb_backup_engine_restore_db_from_backup(b->be, db_dir, wal_dir, ro, bid, &err);
  rocksdb_restore_options_destroy(ro);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_backup_info(pTHX_ rdbx_backup *b) {
  const rocksdb_backup_engine_info_t *info;
  AV                                 *av;
  int                                 i, n;

  rdbx_backup_check(aTHX_ b);
  av   = newAV();
  info = rocksdb_backup_engine_get_backup_info(b->be);
  n    = rocksdb_backup_engine_info_count(info);
  for (i = 0; i < n; i++) {
    HV *hv = newHV();
    (void)hv_stores(hv, "id", newSVuv(rocksdb_backup_engine_info_backup_id(info, i)));
    (void)hv_stores(hv, "timestamp", newSViv((IV)rocksdb_backup_engine_info_timestamp(info, i)));
    (void)hv_stores(hv, "size", rdbx_u64(aTHX_ rocksdb_backup_engine_info_size(info, i)));
    (void)hv_stores(hv, "number_files", newSVuv(rocksdb_backup_engine_info_number_files(info, i)));
    av_push(av, newRV_noinc((SV *)hv));
  }
  rocksdb_backup_engine_info_destroy(info);
  return newRV_noinc((SV *)av);
}

/* ------------------------------------------------------------------------------------------------------------------
 * SST file writer
 * --------------------------------------------------------------------------------------------------------------- */

SV *rdbx_sst_new(pTHX_ const char *optstr) {
  char              *err  = NULL;
  rocksdb_options_t *opts = rdbx_options(NULL, optstr, &err);
  rdbx_sst          *s;
  if (err) rdbx_throw(aTHX_ err);
  Newxz(s, 1, rdbx_sst);
  s->pid     = rdbx_getpid();
  s->merges  = rdbx_names_merge(optstr, 0);
  s->options = opts;
  s->env     = rocksdb_envoptions_create();
  s->w       = rocksdb_sstfilewriter_create(s->env, s->options);
  return rdbx_wrap(aTHX_ s, RDBX_T_SST, CLASS_SST);
}

void rdbx_sst_free(pTHX_ rdbx_sst *s) {
  if (rdbx_getpid() == s->pid) {
    rocksdb_sstfilewriter_destroy(s->w);
    rocksdb_envoptions_destroy(s->env);
    rocksdb_options_destroy(s->options);
  }
  Safefree(s);
}

static void rdbx_sst_check(pTHX_ rdbx_sst *s) {
  if (rdbx_getpid() != s->pid) rdbx_croak(aTHX_ "SST file writer was created in another process");
}

void rdbx_sst_open(pTHX_ rdbx_sst *s, const char *file) {
  char *err = NULL;
  rdbx_sst_check(aTHX_ s);
  rocksdb_sstfilewriter_open(s->w, file, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_sst_op(pTHX_ rdbx_sst *s, int op, SV *key, SV *value) {
  int         range = op == RDBX_OP_DELETE_RANGE;
  STRLEN      klen, vlen = 0;
  const char *k = rdbx_bytes(aTHX_ key, &klen, range ? "start key" : "key"), *v = NULL;
  char       *err = NULL;
  if (op != RDBX_OP_DELETE) v = rdbx_bytes(aTHX_ value, &vlen, range ? "limit key" : "value");
  rdbx_check_size(aTHX_ klen, vlen);
  rdbx_sst_check(aTHX_ s);
  /* Reading such a merge from a database without a merge operator crashes */
  if (op == RDBX_OP_MERGE && !s->merges)
    rdbx_throw_msg(aTHX_ "Not implemented: Provide a merge_operator when creating the SST file writer");
  if (op == RDBX_OP_PUT) rocksdb_sstfilewriter_put(s->w, k, klen, v, vlen, &err);
  else if (op == RDBX_OP_MERGE) rocksdb_sstfilewriter_merge(s->w, k, klen, v, vlen, &err);
  else if (op == RDBX_OP_DELETE) rocksdb_sstfilewriter_delete(s->w, k, klen, &err);
  else rocksdb_sstfilewriter_delete_range(s->w, k, klen, v, vlen, &err);
  if (err) rdbx_throw(aTHX_ err);
}

void rdbx_sst_finish(pTHX_ rdbx_sst *s) {
  char *err = NULL;
  rdbx_sst_check(aTHX_ s);
  rocksdb_sstfilewriter_finish(s->w, &err);
  if (err) rdbx_throw(aTHX_ err);
}

SV *rdbx_sst_file_size(pTHX_ rdbx_sst *s) {
  uint64_t size = 0;
  rdbx_sst_check(aTHX_ s);
  rocksdb_sstfilewriter_file_size(s->w, &size);
  return rdbx_u64(aTHX_ size);
}
