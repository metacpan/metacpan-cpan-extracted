/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself. */

#ifndef SQLAXS_H
#define SQLAXS_H

/* ppport.h has to come last */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"

/* Bind values of most statements fit here, so collecting them needs no allocation */
#define SQLAXS_INLINE_BINDS 16

typedef struct sqlaxs_opts sqlaxs_opts;

/* A string we do not own: a hash key or the buffer of a scalar */
typedef struct {
  const char *p;
  STRLEN      len;
  bool        utf8;
} sqlaxs_slice;

/* State of one statement. It lives on the C stack of the XSUB, and everything it points to is owned by a mortal, so an
 * exception at any point leaks nothing. */
typedef struct {
  const sqlaxs_opts  *opts;
  SV                 *sv;      /* the statement, written through buf/cur/cap */
  char               *buf;
  STRLEN              cur, cap;
  SV                **bind;    /* values to return, ready to be pushed */
  SSize_t             nbind, capbind;
  const sqlaxs_slice *col;     /* column the next bind value belongs to, for "bindtype => 'columns'" */
  int                 depth;
  STRLEN              steps;   /* expressions looked at, see DEEPER */
  bool                utf8, taint;
  bool                restart; /* generate the statement again, as characters from the start */
  bool                whole;   /* an expression with an empty part is an error and not shorter */
  SV                 *inline_bind[SQLAXS_INLINE_BINDS];
} sqlaxs_ctx;

/* The options of an object, for the typemap in XS.xs */
const sqlaxs_opts *sqlaxs_self(pTHX_ SV *self);

/* All of these take arguments that have no magic left to run, which the typemaps in XS.xs see to. The caller owns
 * the object that is returned. */
SV *sqlaxs_new(pTHX_ SV *klass, SV **args, I32 n);

/* Missing arguments are undef. Afterwards the statement is in c->sv and the bind values are in
 * c->bind[0 .. c->nbind - 1]. */
void sqlaxs_select(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *table, SV *fields, SV *where, SV *order);
void sqlaxs_insert(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *table, SV *data, SV *options);
void sqlaxs_update(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *table, SV *set, SV *where, SV *options);
void sqlaxs_delete(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *table, SV *where, SV *options);
void sqlaxs_where(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *where, SV *order);
void sqlaxs_values(pTHX_ sqlaxs_ctx *c, const sqlaxs_opts *opts, SV *data);

#endif
