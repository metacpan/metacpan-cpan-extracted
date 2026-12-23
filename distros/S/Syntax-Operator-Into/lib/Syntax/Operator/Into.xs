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

#include "newOP_CUSTOM.c.inc"

enum IntoType {
  INTO_HOLE,
  INTO_PADSV,
  INTO_PADAV,
  INTO_LIST, /* final item might be slurpy */
  INTO_ANONAV,
};

struct IntoBinding {
  enum IntoType type;
  union {
    PADOFFSET padix;                /* for PADSV, PADAV */
    struct {
      size_t nitems;
      struct IntoBinding *item;
      size_t want_min, want_max;
    } list;                         /* for LIST, ANONAV */
  };
};

static bool is_binding_slurpy(const struct IntoBinding *b)
{
  switch(b->type) {
    case INTO_PADAV:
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

    case OP_ANONLIST:
      make_binding_list(b, o);
      b->type = INTO_ANONAV;
      return;

    default:
      croak("(TODO a better message for op_type=%s)",
        PL_op_name[o->op_type]);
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

  size_t kidix = 0;
  bool list_has_slurpy = false;
  for(kid = first; kid; kid = OpSIBLING(kid), kidix++) {
    if(list_has_slurpy)
      croak("TODO: `into` cannot currently have more items after the slurpy");

    make_binding(kidb + kidix, kid);
    if(is_binding_slurpy(kidb + kidix))
      list_has_slurpy = true;
  }

  b->list.nitems   = nkids;
  b->list.item     = kidb;
  b->list.want_min = list_has_slurpy ? nkids - 1 : nkids;
  b->list.want_max = list_has_slurpy ? (size_t)-1 : nkids;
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

      if(n < want_min)
        return false;
      if(want_max != (size_t)-1 && n > want_max)
        return false;
      for(i = 0; i < want_min; i++) {
        if(!check_binding(b->list.item + i, svp[i]))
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
      croak("ARGH! should use do_binding_from_* for type=%d", b->type);
  }

  croak("TODO: unhandled do case type=%d", b->type);
}

static void S_do_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n)
{
  IV i;

  switch(b->type) {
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

    case INTO_LIST:
    case INTO_ANONAV: {
      IV want_min = b->list.want_min;
      for(i = 0; i < b->list.nitems && i < n; i++) {
        if(is_binding_slurpy(b->list.item + i)) {
          do_binding_from_svs(b->list.item + i, svp + i, n - i);
          break;
        }
        else
          do_binding(b->list.item + i, svp[i]);
      }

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

MODULE = Syntax::Operator::Into    PACKAGE = Syntax::Operator::Into

BOOT:
  boot_xs_parse_infix(0.51);

  register_xs_parse_infix("Syntax::Operator::Into::into", &infix_into, NULL);

  XopENTRY_set(&xop_into1, xop_name, "into1");
  XopENTRY_set(&xop_into1, xop_desc, "scalar destructuring bind");
  XopENTRY_set(&xop_into1, xop_class, OA_UNOP_AUX);
  Perl_custom_op_register(aTHX_ &pp_into1, &xop_into1);

  XopENTRY_set(&xop_into, xop_name, "into");
  XopENTRY_set(&xop_into, xop_desc, "list destructuring bind");
  XopENTRY_set(&xop_into, xop_class, OA_UNOP_AUX);
  Perl_custom_op_register(aTHX_ &pp_into, &xop_into);
