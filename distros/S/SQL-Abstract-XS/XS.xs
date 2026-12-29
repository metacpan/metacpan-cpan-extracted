/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself. */

/* Thin shim: the typemaps fetch the arguments, every XSUB forwards them to sqlaxs.c and returns the result. */

#define PERL_NO_GET_CONTEXT
#include "sqlaxs.h"

/* An argument without magic: tied and other magical scalars are fetched once, into a copy. This is the only place
 * where Perl code may run. The type only exists to give arguments a typemap. */
typedef SV *fetched_sv;
#define FETCHED(sv) (SvGMAGICAL(sv) ? sv_mortalcopy(sv) : (sv))

/* The statement and its bind values, or only the statement in scalar context */
#define RETURN_STATEMENT \
  STMT_START { \
    if (GIMME_V == G_LIST) { \
      SSize_t i_; \
      EXTEND(SP, cx.nbind + 1); \
      PUSHs(cx.sv); \
      for (i_ = 0; i_ < cx.nbind; i_++) PUSHs(cx.bind[i_]); \
    } \
    else XPUSHs(cx.sv); \
  } STMT_END

MODULE = SQL::Abstract::XS  PACKAGE = SQL::Abstract::XS

PROTOTYPES: DISABLE

TYPEMAP: <<END
const sqlaxs_opts *	T_SQLAXS_SELF
fetched_sv		T_SQLAXS_ARG

INPUT
T_SQLAXS_SELF
	$var = sqlaxs_self(aTHX_ $arg)
T_SQLAXS_ARG
	$var = FETCHED($arg)
END

SV *
new(klass, ...)
    fetched_sv klass
  PREINIT:
    I32 i;
  CODE:
    for (i = 1; i < items; i++) ST(i) = FETCHED(ST(i));
    RETVAL = sqlaxs_new(aTHX_ klass, &ST(1), items - 1);
  OUTPUT:
    RETVAL

void
select(self, table, fields = &PL_sv_undef, where = &PL_sv_undef, order = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv table
    fetched_sv fields
    fetched_sv where
    fetched_sv order
  PREINIT:
    sqlaxs_ctx cx;
  PPCODE:
    sqlaxs_select(aTHX_ &cx, self, table, fields, where, order);
    RETURN_STATEMENT;

void
insert(self, table, data, options = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv table
    fetched_sv data
    fetched_sv options
  PREINIT:
    sqlaxs_ctx cx;
  PPCODE:
    sqlaxs_insert(aTHX_ &cx, self, table, data, options);
    RETURN_STATEMENT;

void
update(self, table, set, where = &PL_sv_undef, options = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv table
    fetched_sv set
    fetched_sv where
    fetched_sv options
  PREINIT:
    sqlaxs_ctx cx;
  PPCODE:
    sqlaxs_update(aTHX_ &cx, self, table, set, where, options);
    RETURN_STATEMENT;

void
delete(self, table, where = &PL_sv_undef, options = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv table
    fetched_sv where
    fetched_sv options
  PREINIT:
    sqlaxs_ctx cx;
  PPCODE:
    sqlaxs_delete(aTHX_ &cx, self, table, where, options);
    RETURN_STATEMENT;

void
where(self, where = &PL_sv_undef, order = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv where
    fetched_sv order
  PREINIT:
    sqlaxs_ctx cx;
  PPCODE:
    sqlaxs_where(aTHX_ &cx, self, where, order);
    RETURN_STATEMENT;

void
values(self, data = &PL_sv_undef)
    const sqlaxs_opts *self
    fetched_sv data
  PREINIT:
    sqlaxs_ctx cx;
    SSize_t i;
  PPCODE:
    sqlaxs_values(aTHX_ &cx, self, data);
    if (GIMME_V == G_LIST) {
      if (cx.nbind > 0) EXTEND(SP, cx.nbind);
      for (i = 0; i < cx.nbind; i++) PUSHs(cx.bind[i]);
    }
    else if (cx.nbind < 0) XPUSHs(&PL_sv_undef);
    else mXPUSHi(cx.nbind);
