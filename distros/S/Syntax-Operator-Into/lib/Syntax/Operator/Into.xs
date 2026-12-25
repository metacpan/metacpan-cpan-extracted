/*  You may distribute under the terms of either the GNU General Public License
 *  or the Artistic License (the same terms as Perl itself)
 *
 *  (C) Paul Evans, 2026 -- leonerd@leonerd.org.uk
 */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "keywords.h"

#define HAVE_PERL_VERSION(R, V, S) \
    (PERL_REVISION > (R) || (PERL_REVISION == (R) && (PERL_VERSION > (V) || (PERL_VERSION == (V) && (PERL_SUBVERSION >= (S))))))

#include "XSParseInfix.h"
#include "XSParseKeyword.h"

#include "newOP_CUSTOM.c.inc"

/* the versions of perl that do or don't have ck_warner() are a bit
 * inconsistent
 */
#ifndef ck_warner
#  define ck_warner(err, ...)  \
      STMT_START {                   \
        if(ckWARN(err))              \
          warner(err, __VA_ARGS__);  \
      } STMT_END
#endif

/* In order to recognise the `__` syntax, we need some custom op. This function
 * won't ever actually be called
 */
static OP *pp_yada(pTHX)
{
  croak("pp_yada: Not implemented");
}

enum IntoType {
  INTO_HOLE,
  INTO_HOLE_LIST,
  INTO_PADSV,
  INTO_PADAV,
  INTO_PADHV,
  INTO_LIST, /* final item might be slurpy */
  INTO_ANONAV,
};

struct IntoBinding {
  enum IntoType type;
  union {
    PADOFFSET padix;                /* for PADSV, PADAV, PADHV */
    struct {
      size_t nitems;
      struct IntoBinding *item;
      size_t want_min, want_max, trailing;
    } list;                         /* for LIST, ANONAV */
  };
};

static bool is_binding_slurpy(const struct IntoBinding *b)
{
  switch(b->type) {
    case INTO_HOLE_LIST:
    case INTO_PADAV:
    case INTO_PADHV:
      return true;
  }
  return false;
}

#define make_binding_list(b, o)  S_make_binding_list(aTHX_ b, o)
static void S_make_binding_list(pTHX_ struct IntoBinding *b, OP *o);

#define make_binding(b, o)  S_make_binding(aTHX_ b, o)
static void S_make_binding(pTHX_ struct IntoBinding *b, OP *o)
{
  /* b has already been allocated, we just have to fill it */
  switch(o->op_type) {
    case OP_UNDEF:
      b->type = INTO_HOLE;
      return;

    case OP_PADSV:
      b->type = INTO_PADSV;
      b->padix = o->op_targ;
      return;

    case OP_PADAV:
      b->type = INTO_PADAV;
      b->padix = o->op_targ;
      return;

    case OP_PADHV:
      b->type = INTO_PADHV;
      b->padix = o->op_targ;
      return;

    case OP_ANONLIST:
      make_binding_list(b, o);
      b->type = INTO_ANONAV;
      return;

    case OP_CUSTOM:
      if(o->op_ppaddr == &pp_yada) {
        b->type = INTO_HOLE_LIST;
        return;
      }
      /* FALLTHROUGH */
    default:
      croak("Cannot use %s in the binding list for `into` operator",
        OP_DESC(o));
  }
}

static void S_make_binding_list(pTHX_ struct IntoBinding *b, OP *o)
{
  OP *first = cLISTOPo->op_first;
  assert(first->op_type == OP_PUSHMARK);
  first = OpSIBLING(first);

  OP *kid;

  size_t nkids = 0;
  for(kid = first; kid; kid = OpSIBLING(kid))
    nkids++;

  struct IntoBinding *kidb;
  Newx(kidb, nkids, struct IntoBinding);

  b->list.nitems   = nkids;
  b->list.item     = kidb;
  b->list.want_min = 0;
  b->list.want_max = nkids;
  b->list.trailing = 0;

  size_t kidix = 0;
  for(kid = first; kid; kid = OpSIBLING(kid), kidix++) {
    make_binding(kidb + kidix, kid);

    if(is_binding_slurpy(kidb + kidix)) {
      kid = OpSIBLING(kid);
      kidix++;
      b->list.want_max = (size_t)-1;
      break;
    }
    b->list.want_min++;
  }
  for(/**/; kid; kid = OpSIBLING(kid), kidix++) {
    make_binding(kidb + kidix, kid);
    if(is_binding_slurpy(kidb + kidix))
      croak("At most one slurpy item is supportd in an `into` list");
    b->list.want_min++;
    b->list.trailing++;
  }
}

#define check_binding_from_svs(b, svp, n)  S_check_binding_from_svs(aTHX_ b, svp, n)
static bool S_check_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n);

#define check_binding(b, from)  S_check_binding(aTHX_ b, from)
static bool S_check_binding(pTHX_ const struct IntoBinding *b, SV *from)
{
  switch(b->type) {
    case INTO_HOLE:
    case INTO_PADSV:
      /* any SV is fine */
      return true;

    case INTO_ANONAV: {
      /* TODO: Allow objects that have AV'ify overload */
      if(!SvROK(from) || SvTYPE(SvRV(from)) != SVt_PVAV)
        return false;
      AV *av = (AV *)SvRV(from);
      if(SvMAGICAL(av))
        croak("TODO: cannot currently handle magical AVs");
      if(!check_binding_from_svs(b, AvARRAY(av), av_count(av)))
        return false;
      return true;
    }
  }

  croak("TODO: unhandled check case type=%d", b->type);
}

static bool S_check_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n)
{
  IV i;

  switch(b->type) {
    case INTO_LIST:
    case INTO_ANONAV: {
      IV nitems   = b->list.nitems,
         want_min = b->list.want_min,
         want_max = b->list.want_max;
      IV leading = want_min - b->list.trailing;

      if(n < want_min)
        return false;
      if(want_max != (size_t)-1 && n > want_max)
        return false;

      /* For the leading items, the index in svp matches the index in items */
      for(i = 0; i < leading; i++) {
        if(!check_binding(b->list.item + i, svp[i]))
          return false;
      }
      /* For trailing items we have to calculate */
      IV slurpyskip = n - want_min - 1;
      for(i = nitems - b->list.trailing; i < nitems; i++) {
        if(!check_binding(b->list.item + i, svp[i + slurpyskip]))
          return false;
      }
      return true;
    }
  }

  croak("TODO: unhandled check case type=%d", b->type);
}

#define do_binding_from_svs(b, svp, n)  S_do_binding_from_svs(aTHX_ b, svp, n)
static void S_do_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n);

#define do_binding(b, from)  S_do_binding(aTHX_ b, from)
static void S_do_binding(pTHX_ const struct IntoBinding *b, SV *from)
{
  SV **svp;

  switch(b->type) {
    case INTO_HOLE:
      return;

    case INTO_PADSV:
      svp = &PAD_SVl(b->padix);
      save_clearsv(svp);
      sv_setsv_mg(*svp, from);
      return;

    case INTO_ANONAV: {
      AV *av = (AV *)SvRV(from);
      do_binding_from_svs(b, AvARRAY(av), av_count(av));
      return;
    }

    case INTO_PADAV:
    case INTO_PADHV:
      croak("ARGH! should use do_binding_from_* for type=%d", b->type);
  }

  croak("TODO: unhandled do case type=%d", b->type);
}

static void S_do_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n)
{
  IV i;

  switch(b->type) {
    case INTO_HOLE_LIST:
      return;

    case INTO_PADAV: {
      save_clearsv(&(PAD_SVl(b->padix)));
      AV *av = (AV *)PAD_SVl(b->padix);
      assert(SvTYPE(av) == SVt_PVAV);

      av_clear(av);
      av_extend(av, n - 1);

      for (i = 0; i < n; i++) {
        if(av_store(av, i, svp[i]))
          SvREFCNT_inc_NN(svp[i]);
      }

      return;
    }

    case INTO_PADHV: {
      save_clearsv(&PAD_SVl(b->padix));
      HV *hv = (HV *)PAD_SVl(b->padix);
      assert(SvTYPE(hv) == SVt_PVHV);

      if(n % 2)
        ck_warner(packWARN(WARN_MISC),
          "Odd number of elements in hash assignment via `into` operator");

      hv_clear(hv);

      for(i = 0; i < n; i += 2) {
        SV *key = svp[i];
        SV *val = (i+1) < n ? svp[i+1] : &PL_sv_undef;

        if(hv_store_ent(hv, key, val, 0))
          SvREFCNT_inc(val);
      }

      return;
    }

    case INTO_LIST:
    case INTO_ANONAV: {
      IV want_min = b->list.want_min,
         trailing = b->list.trailing;
      IV leading = want_min - b->list.trailing;
      for(i = 0; i < leading && i < n; i++)
        do_binding(b->list.item + i, svp[i]);
      if(is_binding_slurpy(b->list.item + i)) {
        do_binding_from_svs(b->list.item + i, svp + i, n - i - trailing);
        i++;
      }
      IV slurpyskip = n - want_min - 1;
      for(/**/; i < b->list.nitems; i++)
        do_binding(b->list.item + i, svp[i + slurpyskip]);
      return;
    }

    case INTO_PADSV:
      croak("ARGH! should use do_binding() for type=%d", b->type);
  }

  croak("TODO: unhandled do case type=%d", b->type);
}

XOP xop_into1;
static OP *pp_into1(pTHX)
{
  dSP;
  const struct IntoBinding *b = (const struct IntoBinding *)cUNOP_AUX->op_aux;

  SV *sv = TOPs;

  if(check_binding(b, sv)) {
    do_binding(b, sv);
    TOPs = &PL_sv_yes;
  }
  else
    TOPs = &PL_sv_no;

  RETURN;
}

XOP xop_into;
static OP *pp_into(pTHX)
{
  dSP;
  dMARK;
  const struct IntoBinding *b = (const struct IntoBinding *)cUNOP_AUX->op_aux;

  IV got_nitems = SP - MARK;
  bool ok = false;

  assert(b->type == INTO_LIST);

  if(!check_binding_from_svs(b, MARK + 1, got_nitems))
    goto ret_no;

  do_binding_from_svs(b, MARK + 1, got_nitems);

  ok = true;
ret_no:
  SP -= (got_nitems - 1);
  TOPs = ok ? &PL_sv_yes : &PL_sv_no;

  RETURN;
}

static bool is_scalar_op(OP *o)
{
  switch(o->op_type) {
    case OP_PADSV:
      return true;
  }

  return false;
}

static void parse_into(pTHX_ U32 flags, SV **parsedata, void *hookdata)
{
  /* We don't need to parse anything else for the operator name itself, but we
   * do need to set up the PL_in_my context for variables in the RHS
   */
  PL_parser->in_my = KEY_my;
}

static OP *newop_into(pTHX_ U32 flags, OP *lhs, OP *rhs, SV **parsedata, void *hookdata)
{
  /* reset in_my */
  PL_parser->in_my = 0;

  /* TODO(leonerd):
   *   (optional eventually): peek at the LHS tree looking for statically
   *   obviously-stupid things about it.
   */

  if((rhs->op_type != OP_NULL || rhs->op_targ != OP_LIST))
    croak("ARGH? expected RHS of `into` to be an ex-list OP");

  OP *first = cLISTOPx(rhs)->op_first;
  if(first->op_type != OP_PUSHMARK)
    croak("ARGH? expected first kid to be OP_PUSHMARK");
  OP *kid = OpSIBLING(first);

  struct IntoBinding *b;
  Newx(b, 1, struct IntoBinding);

  if(is_scalar_op(kid) && !OpSIBLING(kid)) {
    /* special structure for a single scalar binding */
    make_binding(b, kid);
    op_free(rhs);

    lhs = op_contextualize(lhs, G_SCALAR);
    return newUNOP_AUX_CUSTOM(&pp_into1, 0, lhs, (UNOP_AUX_item *)b);
  }
  else {
    make_binding_list(b, rhs);
    b->type = INTO_LIST;
    op_free(rhs);

    lhs = op_contextualize(op_force_list(lhs), G_LIST);
    return newUNOP_AUX_CUSTOM(&pp_into, 0, lhs, (UNOP_AUX_item *)b);
  }
}

struct XSParseInfixHooks infix_into = {
  .cls       = XPI_CLS_MATCH_MISC,
  .rhs_flags = XPI_OPERAND_LIST,

  .parse = &parse_into,
  .new_op = &newop_into,
};

static int build_yada(pTHX_ OP **out, XSParseKeywordPiece *args[], size_t nargs, void *hookdata)
{
  /* no pieces */
  *out = newOP_CUSTOM(&pp_yada, 0);
  return KEYWORD_PLUGIN_EXPR;
}

struct XSParseKeywordHooks keyword_yada = {
  .flags = XPK_FLAG_EXPR,
  /* TODO: .permit = (only during RHS of `into`) */

  .pieces = (const struct XSParseKeywordPieceType []){0},
  .build  = &build_yada,
};

MODULE = Syntax::Operator::Into    PACKAGE = Syntax::Operator::Into

BOOT:
  boot_xs_parse_infix(0.51);
  boot_xs_parse_keyword(0.51);

  register_xs_parse_infix("Syntax::Operator::Into::into", &infix_into, NULL);

  /* It would be nice to name this '...' as it would look good syntax-wise.
   * But we can't (see docs in TODO section).
   */
  register_xs_parse_keyword("__", &keyword_yada, NULL);

  XopENTRY_set(&xop_into1, xop_name, "into1");
  XopENTRY_set(&xop_into1, xop_desc, "scalar destructuring bind");
  XopENTRY_set(&xop_into1, xop_class, OA_UNOP_AUX);
  Perl_custom_op_register(aTHX_ &pp_into1, &xop_into1);

  XopENTRY_set(&xop_into, xop_name, "into");
  XopENTRY_set(&xop_into, xop_desc, "list destructuring bind");
  XopENTRY_set(&xop_into, xop_class, OA_UNOP_AUX);
  Perl_custom_op_register(aTHX_ &pp_into, &xop_into);
