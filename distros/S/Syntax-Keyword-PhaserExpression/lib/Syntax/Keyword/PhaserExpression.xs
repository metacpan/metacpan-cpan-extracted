/*  You may distribute under the terms of either the GNU General Public License
 *  or the Artistic License (the same terms as Perl itself)
 *
 *  (C) Paul Evans, 2024 -- leonerd@leonerd.org.uk
 */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "XSParseKeyword.h"

#include "perl-backcompat.c.inc"

#include "cv_set_anysv_refcounted.c.inc"

#define disarm_lvintro(o)  S_disarm_lvintro(aTHX_ o)
static void S_disarm_lvintro(pTHX_ OP *o)
{
  switch(o->op_type) {
    case OP_PADANY:
    case OP_PADSV:
    case OP_PADAV:
    case OP_PADHV:
      o->op_private &= ~OPpLVAL_INTRO;
      break;
  }

  if(o->op_flags & OPf_KIDS) {
    for(OP *kid = cUNOPo->op_first; kid; kid = OpSIBLING(kid)) {
      disarm_lvintro(kid);
    }
  }
}

static bool permit_phaseexpr(pTHX_ void *hookdata)
{
  /* Evil hackery. We don't want to take over perl's BEGIN { ... } syntax, so
   * lets peek to see if the next token is a '{'
   */
  lex_read_space(0);
  if(lex_peek_unichar(0) == '{')
    return false;

  return true;
}

static int build_begin(pTHX_ OP **out, XSParseKeywordPiece *args[], size_t nargs, void *hookdata)
{
  assert(nargs >= 1);
  OP *expr = args[0]->op;

  disarm_lvintro(expr);

  OP *start = LINKLIST(expr);
  expr->op_next = NULL;

  ENTER;
  SAVEVPTR(PL_op);
  PL_op = start;

  SAVESPTR(PL_curpad);
  PL_curpad = PadARRAY(PL_comppad);

  U32 mark = PL_stack_sp - PL_stack_base;

  CALLRUNOPS(aTHX);

  U32 height = PL_stack_sp - PL_stack_base - mark;
  if(height) {
    dSP;
    /* TODO: Think about list-context */
    SV *ret = POPs;

    if(height > 1)
      warn("TODO: need to pop %d more items from the staack", height - 1);

    *out = newSVOP(OP_CONST, 0, SvREFCNT_inc(ret));
    /* Set this flag so it doesn't warn about being useless in void context */
    (*out)->op_private |= OPpCONST_SHORTCIRCUIT;
    PUTBACK;
  }
  else
    *out = newOP(OP_NULL, 0);

  LEAVE;

  return KEYWORD_PLUGIN_EXPR;
}

/* XSANY.any_sv stores an AV whose elements are
 *   [0] = (UV) exprstart op
 *   [1] = pad
 *   [2] = (UV) result padix
 */

static XS(invoke_hoisted);
static XS(invoke_hoisted)
{
  dXSARGS;
  SV **auxsvs = AvARRAY((AV *)XSANY_sv);

  SAVEVPTR(PL_op);
  PL_op = (OP *)SvUV(auxsvs[0]);

  SAVESPTR(PL_curpad);
  PL_curpad = PadARRAY((PAD *)auxsvs[1]);

  U32 wasmark = PL_stack_sp - PL_stack_base;

  CALLRUNOPS(aTHX);

  U32 height = PL_stack_sp - PL_stack_base - wasmark;
  if(height) {
    dSP;
    SV *ret = POPs;

    SV *padsv = PAD_SVl(SvUV(auxsvs[2]));
    sv_setsv(padsv, ret);
    SvREADONLY_on(padsv);

    PUTBACK;
  }

  XSRETURN(0);
}

OP *pp_padsv_maybe(pTHX)
{
  dSP;

  if(GIMME_V != G_VOID) {
    EXTEND(SP, 1);
    PUSHs(SvREFCNT_inc(PL_curpad[PL_op->op_targ]));
  }

  RETURN;
}

enum Phaser {
  PHASER_BEGIN, /* not used here */
  PHASER_UNITCHECK,
  PHASER_CHECK,
  PHASER_INIT,
};

static int build_phaser(pTHX_ OP **out, XSParseKeywordPiece *args[], size_t nargs, void *hookdata)
{
  assert(nargs >= 1);
  OP *expr = args[0]->op;

  disarm_lvintro(expr);

  OP *start = LINKLIST(expr);
  expr->op_next = NULL;

  AV *auxav = newAV();

  av_push(auxav, newSVuv(PTR2UV(start))); /* [0] */

  /* Pads are just AVs */
  av_push(auxav, (SV *)AvREFCNT_inc(PL_comppad)); /* [1] */

  PADOFFSET result_padix = pad_alloc(OP_PADSV, SVs_PADTMP|SVf_READONLY);
  av_push(auxav, newSVuv(result_padix));

  CV *cv = newXS(NULL, &invoke_hoisted, __FILE__);

  cv_set_anysv_refcounted(cv, (SV *)auxav);

  switch((enum Phaser)PTR2UV(hookdata)) {
    case PHASER_BEGIN: NOT_REACHED;
    case PHASER_CHECK:
      av_create_and_unshift_one(&PL_checkav, newRV_noinc(MUTABLE_SV(cv)));
      break;
    case PHASER_INIT:
      av_create_and_push(&PL_initav, newRV_noinc(MUTABLE_SV(cv)));
      break;
  }

  /* A regular OP_PADSV would warn about void context */
  *out = newOP(OP_CUSTOM, 0);
  (*out)->op_ppaddr = &pp_padsv_maybe;
  (*out)->op_targ = result_padix;

  return KEYWORD_PLUGIN_EXPR;
}

static const struct XSParseKeywordHooks hooks_begin = {
  .flags = XPK_FLAG_EXPR,

  .permit = &permit_phaseexpr,

  .pieces = (const struct XSParseKeywordPieceType[]){
    XPK_TERMEXPR,
    0,
  },
  .build  = &build_begin,
};

static const struct XSParseKeywordHooks hooks_phaser = {
  .flags = XPK_FLAG_EXPR,

  .permit = &permit_phaseexpr,

  .pieces = (const struct XSParseKeywordPieceType[]){
    XPK_TERMEXPR,
    0,
  },
  .build  = &build_phaser,
};

MODULE = Syntax::Keyword::PhaserExpression    PACKAGE = Syntax::Keyword::PhaserExpression

BOOT:
  boot_xs_parse_keyword(0.13);

  register_xs_parse_keyword("BEGIN", &hooks_begin, NULL);
  register_xs_parse_keyword("CHECK", &hooks_phaser, INT2PTR(void *, PHASER_CHECK));
  register_xs_parse_keyword("INIT",  &hooks_phaser, INT2PTR(void *, PHASER_INIT));
