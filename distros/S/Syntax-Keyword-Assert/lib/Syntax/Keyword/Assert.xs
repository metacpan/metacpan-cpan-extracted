#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "XSParseKeyword.h"

#define HAVE_PERL_VERSION(R, V, S) \
    (PERL_REVISION > (R) || (PERL_REVISION == (R) && (PERL_VERSION > (V) || (PERL_VERSION == (V) && (PERL_SUBVERSION >= (S))))))

#include "newUNOP_CUSTOM.c.inc"
#ifndef XSPP_wrapped
#  define XSPP_wrapped(name, nargs, nlists) OP *name(pTHX)
#endif

static bool assert_enabled = TRUE;

#define sv_catsv_unqq(sv, val)  S_sv_catsv_unqq(aTHX_ sv, val)
static void S_sv_catsv_unqq(pTHX_ SV *sv, SV *val)
{
  if(!SvOK(val)) {
    sv_catpvs(sv, "undef");
    return;
  }

#ifdef SvIsBOOL
  if(SvIsBOOL(val)) {
    SvTRUE(val) ? sv_catpvs(sv, "true") : sv_catpvs(sv, "false");
    return;
  }
#endif

  if(!SvPOK(val)) {
    sv_catsv(sv, val);
    return;
  }

#ifdef SVf_QUOTEDPREFIX
  sv_catpvf(sv, "%" SVf_QUOTEDPREFIX, SVfARG(val));
#else
  sv_catpvf(sv, "\"%" SVf "\"", SVfARG(val));
#endif
}

static XOP xop_assert;
static OP *pp_assert(pTHX)
{
  dSP;
  SV *val = POPs;

  if(SvTRUE(val))
    RETURN;

  SV *msg = sv_2mortal(newSVpvs("Assertion failed ("));
  sv_catsv_unqq(msg, val);
  sv_catpvs(msg, ")");
  croak_sv(msg);
}

/* Called after msgop is evaluated to croak with the message */
static XOP xop_assert_croak;
static OP *pp_assert_croak(pTHX)
{
  dSP;
  SV *custom_msg = POPs;
  croak_sv(custom_msg);
}

enum BinopType {
    BINOP_NONE,
    BINOP_NUM_EQ,
    BINOP_NUM_NE,
    BINOP_NUM_LT,
    BINOP_NUM_GT,
    BINOP_NUM_LE,
    BINOP_NUM_GE,
    BINOP_STR_EQ,
    BINOP_STR_NE,
    BINOP_STR_LT,
    BINOP_STR_GT,
    BINOP_STR_LE,
    BINOP_STR_GE,
    BINOP_ISA,
};

static enum BinopType classify_binop(int type)
{
  switch(type) {
    case OP_EQ:  return BINOP_NUM_EQ;
    case OP_NE:  return BINOP_NUM_NE;
    case OP_LT:  return BINOP_NUM_LT;
    case OP_GT:  return BINOP_NUM_GT;
    case OP_LE:  return BINOP_NUM_LE;
    case OP_GE:  return BINOP_NUM_GE;
    case OP_SEQ: return BINOP_STR_EQ;
    case OP_SNE: return BINOP_STR_NE;
    case OP_SLT: return BINOP_STR_LT;
    case OP_SGT: return BINOP_STR_GT;
    case OP_SLE: return BINOP_STR_LE;
    case OP_SGE: return BINOP_STR_GE;
#if HAVE_PERL_VERSION(5,31,7)
    case OP_ISA: return BINOP_ISA;
#endif
  }
  return BINOP_NONE;
}

/* Get operator string for error message */
static const char *binop_to_str(enum BinopType binoptype)
{
  switch(binoptype) {
    case BINOP_NUM_EQ: return "==";
    case BINOP_NUM_NE: return "!=";
    case BINOP_NUM_LT: return "<";
    case BINOP_NUM_GT: return ">";
    case BINOP_NUM_LE: return "<=";
    case BINOP_NUM_GE: return ">=";
    case BINOP_STR_EQ: return "eq";
    case BINOP_STR_NE: return "ne";
    case BINOP_STR_LT: return "lt";
    case BINOP_STR_GT: return "gt";
    case BINOP_STR_LE: return "le";
    case BINOP_STR_GE: return "ge";
    case BINOP_ISA:    return "isa";
    default:           return "??"; /* unreachable */
  }
}

/* After both operands have run, leave one pair for diagnostics under
 * the pair consumed by Perl's comparison. Fetch magical values once. */
static XOP xop_assert_args;
XSPP_wrapped(pp_assert_args, 2, 0)
{
  dSP;
  SV *lhs = SP[-1];
  SV *rhs = SP[0];
  if(SvGMAGICAL(lhs))
    lhs = sv_mortalcopy(lhs);
  if(SvGMAGICAL(rhs))
    rhs = sv_mortalcopy(rhs);
  SPAGAIN;
  SP[-1] = lhs;
  SP[0] = rhs;
  EXTEND(SP, 2);
  PUSHs(lhs);
  PUSHs(rhs);
  RETURN;
}

static XOP xop_assertbin;
XSPP_wrapped(pp_assertbin, 3, 0)
{
  dSP;
  SV *result = SP[0];
  SV *rhs = SP[-1];
  SV *lhs = SP[-2];
  enum BinopType binoptype = PL_op->op_private;

  bool passed = SvTRUE(result);
  SPAGAIN;
  SP -= 3;
  if(passed)
    RETURN;

  SV *msg = sv_2mortal(newSVpvs("Assertion failed ("));
  sv_catsv_unqq(msg, lhs);
  sv_catpvf(msg, " %s ", binop_to_str(binoptype));
  sv_catsv_unqq(msg, rhs);
  sv_catpvs(msg, ")");
  croak_sv(msg);
}


static bool take_word(pTHX_ const char *word)
{
    char *p = PL_parser->bufptr;
    size_t len = strlen(word);
    if ((size_t)(PL_parser->bufend - p) < len || !memEQ(p, word, len))
        return FALSE;
    if (p + len < PL_parser->bufend && (isWORDCHAR_A(p[len]) || !isASCII(p[len])))
        return FALSE;
    lex_read_to(p + len);
    lex_read_space(0);
    return TRUE;
}

static OP *parse_scalar_term(pTHX_ U32 flags)
{
    OP *op = parse_termexpr(flags);
    if (PL_parser->error_count) {
        op_free(op);
        croak("Invalid assertion expression");
    }
    lex_read_space(0);
    return op ? op_contextualize(op, G_SCALAR) : NULL;
}

/* Let Perl parse each term, including nested commas: a full expression
 * would also consume the comma before the message. */
static OP *parse_operand(pTHX)
{
    return parse_scalar_term(aTHX_ 0);
}

static OP *parse_conjunction(pTHX)
{
    OP *op = parse_operand(aTHX);
    while (take_word(aTHX_ "and"))
        op = newLOGOP(OP_AND, 0, op, parse_operand(aTHX));
    return op;
}

static int parse_assert(pTHX_ OP **out, void *hookdata)
{
    bool parens = lex_peek_unichar(0) == '(';
    OP *condop, *msgop = NULL;
    if (parens) {
        lex_read_unichar(0);
        lex_read_space(0);
        condop = parse_conjunction(aTHX);
        while (1) {
            if (take_word(aTHX_ "or"))
                condop = newLOGOP(OP_OR, 0, condop, parse_conjunction(aTHX));
            else if (take_word(aTHX_ "xor"))
                condop = newBINOP(OP_XOR, 0, condop, parse_conjunction(aTHX));
            else
                break;
        }
        condop = op_contextualize(condop, G_SCALAR);
    }
    else {
        condop = parse_scalar_term(aTHX_ 0);
    }

    if (lex_peek_unichar(0) == ',') {
        lex_read_unichar(0);
        lex_read_space(0);
        msgop = parse_scalar_term(aTHX_ PARSE_OPTIONAL);
    }
    if (parens && lex_read_unichar(0) != ')') {
        op_free(condop);
        op_free(msgop);
        croak("Expected ')' after assertion");
    }

    if (assert_enabled) {
        if (msgop) {
            // With custom message: lazy evaluation using OP_OR
            // assert(cond, msg) becomes: cond || do { croak(msg) }
            //
            // OP_OR: if condop is true, short-circuit; if false, evaluate other
            // We use op_scope to isolate the other branch's op_next chain

            OP *croakop     = newUNOP_CUSTOM(&pp_assert_croak, 0, msgop);
            OP *scopedblock = op_scope(croakop);

            *out = newLOGOP(OP_OR, 0, condop, scopedblock);
        }
        else {
            // Without custom message: check if binary operator for better error
            enum BinopType binoptype = classify_binop(condop->op_type);
            if (binoptype) {
                OP *lhs = cBINOPx(condop)->op_first;
                OP *rhs = op_sibling_splice(condop, lhs, 1, NULL);
                OP *args = newUNOP_CUSTOM(&pp_assert_args, OPf_WANT_SCALAR, rhs);
                op_sibling_splice(condop, lhs, 0, args);
                /* Constant folding may have linked the execution chain already. */
                if (condop->op_next) {
                    rhs->op_next = args;
                    args->op_next = condop;
                }

                *out = newUNOP_CUSTOM(&pp_assertbin, 0, condop);
                (*out)->op_private = binoptype;
            }
            else {
                // Other expressions: use pp_assert
                *out = newUNOP_CUSTOM(&pp_assert, 0, condop);
            }
        }
    }
    else {
        // do nothing.
        op_free(condop);
        if (msgop) {
            op_free(msgop);
        }
        *out = newOP(OP_NULL, 0);
    }

    return KEYWORD_PLUGIN_EXPR;
}

static const struct XSParseKeywordHooks hooks_assert = {
  .permit_hintkey = "Syntax::Keyword::Assert/assert",
  .parse = &parse_assert,
};

MODULE = Syntax::Keyword::Assert    PACKAGE = Syntax::Keyword::Assert

BOOT:
  boot_xs_parse_keyword(0.36);

  XopENTRY_set(&xop_assert, xop_name, "assert");
  XopENTRY_set(&xop_assert, xop_desc, "assert");
  XopENTRY_set(&xop_assert, xop_class, OA_UNOP);
  Perl_custom_op_register(aTHX_ &pp_assert, &xop_assert);

  XopENTRY_set(&xop_assert_args, xop_name, "assert_args");
  XopENTRY_set(&xop_assert_args, xop_desc, "assertion operands");
  XopENTRY_set(&xop_assert_args, xop_class, OA_UNOP);
  Perl_custom_op_register(aTHX_ &pp_assert_args, &xop_assert_args);

  XopENTRY_set(&xop_assertbin, xop_name, "assertbin");
  XopENTRY_set(&xop_assertbin, xop_desc, "assert(binary)");
  XopENTRY_set(&xop_assertbin, xop_class, OA_UNOP);
  Perl_custom_op_register(aTHX_ &pp_assertbin, &xop_assertbin);

  XopENTRY_set(&xop_assert_croak, xop_name, "assert_croak");
  XopENTRY_set(&xop_assert_croak, xop_desc, "assert croak with message");
  XopENTRY_set(&xop_assert_croak, xop_class, OA_UNOP);
  Perl_custom_op_register(aTHX_ &pp_assert_croak, &xop_assert_croak);

  register_xs_parse_keyword("assert", &hooks_assert, NULL);

  {
    const char *enabledstr = getenv("PERL_ASSERT_ENABLED");
    if(enabledstr) {
      SV *sv = newSVpvn(enabledstr, strlen(enabledstr));
      if(!SvTRUE(sv))
        assert_enabled = FALSE;
      SvREFCNT_dec(sv);
    }
  }

