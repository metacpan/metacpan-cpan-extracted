/*
 * Tells which op was running when perl called $SIG{__WARN__} or $SIG{__DIE__}, and what its operands were.
 *
 * No op is changed for this, so a program runs as fast as without it. All is read from what perl has kept to go on
 * after the handler. docs/design.md tells more.
 */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

typedef struct {
    SV    **top;
    SSize_t count;
} values_t;

/* To call the handler, perl has saved PL_op. It is the last one saved, as the handler has not called anything through C. */
static const OP *interrupted_op(pTHX) {
    I32 i = PL_savestack_ix;
    while (i > 0) {
        const ANY *entry = &PL_savestack[i - 1];
        const U8 type = entry->any_uv & SAVE_MASK;
        if (type == SAVEt_OP) return (const OP *)entry[-1].any_ptr;
        i -= 1 + leave_scope_arg_counts[type];
        if (type == SAVEt_ALLOC) i -= entry->any_uv >> SAVE_TIGHT_SHIFT;
    }
    return NULL;
}

/* The handler has a stack of its own, so the values are on the one before */
static const PERL_SI *handler_info(pTHX) {
    const PERL_SI *info = PL_curstackinfo;
    while (info && info->si_type != PERLSI_WARNHOOK && info->si_type != PERLSI_DIEHOOK) info = info->si_prev;
    return info;
}

static values_t interrupted_values(const PERL_SI *info) {
    values_t values = { NULL, 0 };
    if (info && info->si_prev) {
        values.count = AvFILLp(info->si_prev->si_stack);
        values.top = AvARRAY(info->si_prev->si_stack) + values.count;
    }
    return values;
}

/* A copy which leaves the value alone: a tied one is not fetched again, and a temporary one keeps its text.
 * What is a number and a text, as $!, is only the number here. */
static SV *copy_of(pTHX_ SV *value) { return SvNIOK(value) ? newSVnv(SvNV_nomg(value)) : newSVsv_nomg(value); }

/* The left and the right operand, or nothing when these are not two scalars, as for $hash{...} */
static AV *operands_of(pTHX_ const OP *op, values_t values) {
    AV *operands;
    if ((PL_opargs[op->op_type] & OA_CLASS_MASK) != OA_BINOP || values.count < 2) return NULL;
    if (SvTYPE(values.top[-1]) >= SVt_PVAV || SvTYPE(values.top[0]) >= SVt_PVAV) return NULL;
    operands = newAV();
    /* On the left of (...) x 3 is a list, of which this is the last value */
    av_push(operands, op->op_type == OP_REPEAT && op->op_private & OPpREPEAT_DOLIST ? newSViv(0) : copy_of(aTHX_ values.top[-1]));
    av_push(operands, copy_of(aTHX_ values.top[0]));
    return operands;
}

typedef enum { IS_DEFINED, IS_UNDEFINED, IS_UNKNOWN } state_t;

/* A function that could change its operands, such as sprintf, gets an element that does not exist as something that can make it */
static bool is_missing_element(const SV *value, const MAGIC *magic) {
    return magic->mg_type == PERL_MAGIC_defelem && SvTYPE(value) == SVt_PVLV && LvTARG(value) && !SvRMAGICAL(LvTARG(value));
}

/* What a tied variable returns is not known before its turn, and to ask it would run its code. $1 can be read. */
static state_t state_of(pTHX_ SV *value) {
    const MAGIC *magic;
    SV *copy;
    state_t state;
    if (!SvGMAGICAL(value)) return SvOK(value) ? IS_DEFINED : IS_UNDEFINED;
    for (magic = SvMAGIC(value); magic; magic = magic->mg_moremagic) {
        if (magic->mg_type != PERL_MAGIC_sv && !is_missing_element(value, magic)) return IS_UNKNOWN;
    }
    copy = newSVsv(value);
    state = SvOK(copy) ? IS_DEFINED : IS_UNDEFINED;
    SvREFCNT_dec_NN(copy);
    return state;
}

/* The indexes of the arguments of a multiconcat that are not defined. They all are still on the stack. */
static AV *undefined_arguments(pTHX_ const OP *op, values_t values) {
    const SSize_t count = cUNOP_AUXx(op)->op_aux[PERL_MULTICONCAT_IX_NARGS].ssize;
    const bool is_assignment = op->op_flags & OPf_STACKED && !(op->op_private & OPpMULTICONCAT_APPEND);
    AV *undefined = newAV();
    SSize_t i, unknown = -1, unknown_count = 0;
    SV **first = values.top - count + 1 - is_assignment;    /* what is assigned to is above them */
    if (values.count < count + is_assignment) return undefined;
    for (i = 0; i < count; i++) {
        const state_t state = state_of(aTHX_ first[i]);
        if (state == IS_UNKNOWN) { unknown = i; unknown_count++; }
        else if (state == IS_UNDEFINED) av_push(undefined, newSViv(i));
    }
    /* The message is about one of them, so it is clear only when there is no other */
    if (unknown_count == 1 && av_count(undefined) == 0) av_push(undefined, newSViv(unknown));
    else if (unknown_count > 0) av_clear(undefined);
    return undefined;
}

/* The text before, between and after the arguments of a multiconcat, undef where there is none */
static AV *constants_of(pTHX_ const OP *op) {
    const UNOP_AUX_item *aux = cUNOP_AUXx(op)->op_aux;
    const bool is_utf8 = !aux[PERL_MULTICONCAT_IX_PLAIN_PV].pv;
    const char *text = is_utf8 ? aux[PERL_MULTICONCAT_IX_UTF8_PV].pv : aux[PERL_MULTICONCAT_IX_PLAIN_PV].pv;
    AV *constants = newAV();
    SSize_t i;
    for (i = 0; i <= aux[PERL_MULTICONCAT_IX_NARGS].ssize; i++) {
        const SSize_t length = aux[PERL_MULTICONCAT_IX_LENGTHS + i].ssize;
        av_push(constants, length < 0 ? newSV(0) : newSVpvn_utf8(text, length, is_utf8));
        if (length > 0) text += length;
    }
    return constants;
}

/* ---- Functions ---- */

static bool has_operands_on_stack(const OP *op) {
    switch (op->op_type) {
        case OP_PRINT: case OP_SAY: case OP_PRTF: case OP_SPRINTF: case OP_JOIN: case OP_PACK: case OP_DIE: case OP_WARN:
        case OP_SUBSTR: case OP_INDEX: case OP_RINDEX: case OP_HEX: case OP_OCT:
        case OP_SQRT: case OP_LOG: case OP_CHR: return TRUE;
        /* What the optimizer makes of substr($x, 0, $length) */
        default: return strEQ(PL_op_name[op->op_type], "substr_left");
    }
}

/* What is put into the text is another operand, and the warning is the same for it. For s/a/$b/ it is on top of the stack. Before
 * 5.40, perl has taken both off at this time. For substr($text, 0, 1) = $b, which is one op too, it is below the others. */
static bool has_undefined_replacement(pTHX_ const OP *op, values_t values) {
    SSize_t place;
    if (op->op_type == OP_SUBST && cPMOPx(op)->op_pmflags & PMf_CONST) {
#if PERL_VERSION_GE(5, 40, 0)
        place = 0;
#else
        place = op->op_flags & OPf_STACKED ? 2 : 1;
#endif
    }
    else if (op->op_type == OP_SUBSTR && op->op_private & OPpSUBSTR_REPL_FIRST) place = -(op->op_private & 7);
    else return FALSE;
    return values.count + place < 1 || state_of(aTHX_ values.top[place]) != IS_DEFINED;
}

/* Whether nothing of the statement around the op is on the stack yet, when its operands are put there. At the start of a statement
 * the stack is as it was at the start of the block. */
static bool starts_statement(const OP *op) {
    const OP *parent;
    for (; (parent = op_parent((OP *)op)); op = parent) {
        const OP *kid = cUNOPx(parent)->op_first, *before = NULL;
        for (; kid && kid != op; kid = OpSIBLING(kid)) before = kid;
        if (before && (before->op_type == OP_NEXTSTATE || before->op_type == OP_DBSTATE)) return TRUE;
        switch (parent->op_type) {
            /* These take what is on the left off the stack */
            case OP_AND: case OP_OR: case OP_DOR: case OP_COND_EXPR: continue;
            /* The list is below the block */
            case OP_GREPSTART: case OP_SORT: return FALSE;
        }
        if (before && before->op_type != OP_PUSHMARK && !(before->op_type == OP_NULL && !(before->op_flags & OPf_KIDS))) return FALSE;
    }
    return FALSE;
}

/* Where the values of the block start that was running */
static SSize_t start_of_block(const PERL_SI *info) {
    I32 i = info->si_cxix;
    while (i >= 0 && CxTYPE(&info->si_cxstack[i]) == CXt_SUBST) i--;
    return i >= 0 ? info->si_cxstack[i].blk_oldsp : 0;
}

/* A copy of the value, with its text and its number, or an object of its own class when it is not certain */
static SV *known_value(pTHX_ SV *value) {
    const state_t state = value && !SvIS_FREED(value) ? state_of(aTHX_ value) : IS_UNKNOWN;
    if (state == IS_UNKNOWN) return sv_bless(newRV_noinc(newSV(0)), gv_stashpvs("Devel::Pinpoint::Unknown", GV_ADD));
    return state == IS_UNDEFINED ? newSV(0) : newSVsv_nomg(value);
}

#define MOST_VALUES 1000

/* The values of the operands of a function. Where the first one is on the stack is only known at the start of a statement: the handler
 * has taken the place where perl had noted this. Otherwise there may be some more in front. */
static void store_values(pTHX_ HV *found, const OP *op, const PERL_SI *info, values_t values) {
    const bool has_handle = op->op_flags & OPf_STACKED && (op->op_type == OP_PRINT || op->op_type == OP_SAY || op->op_type == OP_PRTF);
    const SSize_t start = start_of_block(info->si_prev);
    const bool is_complete = starts_statement(op) && values.count - start <= MOST_VALUES;
    SSize_t count = values.count - start - (is_complete && has_handle);
    AV *list = newAV();
    if (count > MOST_VALUES) {
        count = MOST_VALUES;
        (void)hv_stores(found, "is_truncated", newSViv(1));
    }
    for (; count > 0; count--) av_push(list, known_value(aTHX_ values.top[1 - count]));
    (void)hv_stores(found, "values", newRV_noinc((SV *)list));
    if (is_complete) (void)hv_stores(found, "is_complete", newSViv(1));
}

/* ---- What is dereferenced, or has a method called on it ---- */

typedef struct {
    const OP *op;       /* the one that B::SourceMap knows */
    SSize_t   step;     /* the number of the dereference in a multideref */
    SV       *value;
} dereference_t;

/* Whether the code that was interrupted has a "use bytes" */
static bool uses_bytes(const PERL_SI *info) {
    return info->si_cxix >= 0 && CopHINTS_get(info->si_cxstack[0].blk_oldcop) & HINT_BYTES;
}

/* The lexical variables of the code that was interrupted. The handler is the first sub on its stack of calls, and has saved them. */
static SV **interrupted_pad(const PERL_SI *info) {
    const PERL_CONTEXT *context = info->si_cxix >= 0 ? &info->si_cxstack[0] : NULL;
    return context && CxTYPE(context) == CXt_SUB && context->blk_sub.prevcomppad ? AvARRAY(context->blk_sub.prevcomppad) : NULL;
}

#ifdef USE_ITHREADS
#  define ITEM_SV(item) (pad[(item)->pad_offset])
#else
#  define ITEM_SV(item) ((item)->sv)
#endif

static SV *index_of(pTHX_ const UNOP_AUX_item *item, int type, bool is_hash, SV **pad) {
    switch (type) {
        case MDEREF_INDEX_padsv: return pad[item->pad_offset];
        case MDEREF_INDEX_gvsv: return GvSV((const GV *)ITEM_SV(item));
        case MDEREF_INDEX_const: return is_hash ? ITEM_SV(item) : sv_2mortal(newSViv(item->iv));
        default: return NULL;
    }
}

/* The element that a step of a multideref has found, or NULL when it takes more than a look to know it */
static SV *element_of(pTHX_ SV *container, SV *index) {
    if (!index || SvGMAGICAL(index) || SvROK(index) || SvRMAGICAL(container)) return NULL;
    if (SvTYPE(container) == SVt_PVHV) {
        /* To fetch what is not there is an error for a hash with locked keys */
        const HE *entry = hv_exists_ent((HV *)container, index, 0) ? hv_fetch_ent((HV *)container, index, FALSE, 0) : NULL;
        return entry ? HeVAL(entry) : NULL;
    }
    else {
        SV **element = av_fetch((AV *)container, SvIV(index), FALSE);
        return element ? *element : NULL;
    }
}

/* What the next action goes on with, or NULL when there is none, or it is not certain */
static SV *next_value(pTHX_ SV *container, UV actions, const UNOP_AUX_item **item, SV **pad) {
    const int index_type = actions & MDEREF_INDEX_MASK;
    if (!container || actions & MDEREF_FLAG_last || index_type == MDEREF_INDEX_none) return NULL;
    ++*item;
    return element_of(aTHX_ container, index_of(aTHX_ *item, index_type, SvTYPE(container) == SVt_PVHV, pad));
}

/* What a multideref starts from in f()->{a}[0]. Before 5.40, perl has taken it off the stack at this time, but it is still there. */
#if PERL_VERSION_GE(5, 40, 0)
#  define VALUE_FOR_MULTIDEREF(values) ((values).count > 0 ? (values).top[0] : NULL)
#else
#  define VALUE_FOR_MULTIDEREF(values) ((values).top[1])
#endif

/* What an action of a multideref works on: a variable, what is on the stack, or what the action before has found */
static SV *subject_of(int action, const UNOP_AUX_item **item, SV **pad, values_t values, SV *found) {
    switch (action) {
        case MDEREF_AV_pop_rv2av_aelem: case MDEREF_HV_pop_rv2hv_helem: return VALUE_FOR_MULTIDEREF(values);
        case MDEREF_AV_vivify_rv2av_aelem: case MDEREF_HV_vivify_rv2hv_helem: return found;
        default: ++*item;
    }
    switch (action) {
        case MDEREF_AV_gvsv_vivify_rv2av_aelem: case MDEREF_HV_gvsv_vivify_rv2hv_helem: return GvSV((const GV *)ITEM_SV(*item));
        case MDEREF_AV_gvav_aelem: return (SV *)GvAV((const GV *)ITEM_SV(*item));
        case MDEREF_HV_gvhv_helem: return (SV *)GvHV((const GV *)ITEM_SV(*item));
        default: return pad[(*item)->pad_offset];
    }
}

/* $hash{...} and $array[...], not $x->{...} */
static bool starts_from_container(int action) {
    return action == MDEREF_AV_padav_aelem || action == MDEREF_AV_gvav_aelem || action == MDEREF_HV_padhv_helem || action == MDEREF_HV_gvhv_helem;
}

typedef enum { WORKS, FAILS, NOT_CERTAIN } outcome_t;

static outcome_t outcome_of(pTHX_ SV *value, bool to_hash, bool is_strict) {
    if (!value || SvGMAGICAL(value) || isGV_with_GP(value)) return NOT_CERTAIN;
    /* A text may be the name of a variable */
    if (!SvROK(value)) return is_strict || !SvOK(value) ? FAILS : NOT_CERTAIN;
    if (SvAMAGIC(value) && gv_handler(SvSTASH(SvRV(value)), to_hash ? to_hv_amg : to_av_amg)) return NOT_CERTAIN;
    return SvTYPE(SvRV(value)) == (to_hash ? SVt_PVHV : SVt_PVAV) ? WORKS : FAILS;
}

/* Perl makes a single multideref of $x->{a}[0]{b}, which does not tell where it has failed. So this goes the same way again, as
 * far as it can without running code of the program. All steps before the one that failed have worked. */
static dereference_t failed_step(pTHX_ const OP *op, const PERL_SI *info, values_t values) {
    static const dereference_t unknown = { NULL, -1, NULL };
    dereference_t found = { cUNOPx(op)->op_first, -1, NULL };
    const UNOP_AUX_item *item = cUNOP_AUXx(op)->op_aux;
    SV **pad = interrupted_pad(info);
    SV *value = NULL;
    UV actions = item->uv;
    if (!pad) return unknown;
    do {
        int action;
        if ((actions & MDEREF_ACTION_MASK) == MDEREF_reload) actions = (++item)->uv;
        action = actions & MDEREF_ACTION_MASK;
        value = subject_of(action, &item, pad, values, value);
        if (!starts_from_container(action)) {
            const outcome_t outcome = outcome_of(aTHX_ value, action >= MDEREF_HV_pop_rv2hv_helem, cBOOL(op->op_private & HINT_STRICT_REFS));
            found.step++;
            found.value = value;
            if (outcome == FAILS) return found;
            value = outcome == WORKS ? SvRV(value) : NULL;
        }
        value = next_value(aTHX_ value, actions, &item, pad);
        actions >>= MDEREF_SHIFT;
    } while (value);
    return unknown;
}

/* The op that gives the sub to call: the last one */
static const OP *called_op(const OP *op) {
    const OP *kid = op->op_flags & OPf_KIDS ? cUNOPx(op)->op_first : NULL;
    if (kid && !OpHAS_SIBLING(kid) && kid->op_flags & OPf_KIDS) kid = cUNOPx(kid)->op_first;
    while (kid && OpHAS_SIBLING(kid)) kid = OpSIBLING(kid);
    return kid;
}

static dereference_t interrupted_dereference(pTHX_ const OP *op, const PERL_SI *info, values_t values) {
    dereference_t found = { NULL, -1, NULL };
    if (op->op_type == OP_MULTIDEREF) return failed_step(aTHX_ op, info, values);
    if (values.count < 1) return found;
    switch (op->op_type) {
        case OP_RV2SV: case OP_RV2AV: case OP_RV2HV:
            found.op = op;
            found.value = values.top[0];
            break;
        case OP_ENTERSUB:
            found.op = called_op(op);
            found.value = values.top[0];
            break;
        case OP_METHOD: case OP_METHOD_NAMED: case OP_METHOD_SUPER: case OP_METHOD_REDIR: case OP_METHOD_REDIR_SUPER:
            found.op = op;
            /* The first argument. Its mark is the last one, when the handler is called in a statement of its own. */
            if (TOPMARK >= 0 && TOPMARK < values.count) found.value = values.top[TOPMARK + 1 - values.count];
            break;
        default: break;
    }
    return found;
}

/* "ARRAY reference" or "User object", or nothing for what is no reference */
static SV *kind_of(pTHX_ SV *value) {
    if (!value || !SvROK(value)) return newSV(0);
    if (SvOBJECT(SvRV(value))) return newSVpvf("%" SVf " object", SVfARG(sv_ref(NULL, SvRV(value), TRUE)));
    return newSVpvf("%s reference", sv_reftype(SvRV(value), FALSE));
}

/* The text of what is no reference, as perl has seen it: a tied variable is not fetched again */
static SV *text_of(pTHX_ SV *value) {
    return value && SvOK(value) && !SvROK(value) ? newSVpvf("%" SVf, SVfARG(sv_mortalcopy_flags(value, 0))) : newSV(0);
}

MODULE = Devel::Pinpoint  PACKAGE = Devel::Pinpoint

PROTOTYPES: DISABLE

# Whether perl takes the number of this value, and does not look at its text, as for $!
bool
_has_number(SV *value)
  CODE:
    RETVAL = cBOOL(SvNIOK(value));
  OUTPUT:
    RETVAL

# { op, address } of the op that was running, with { operands }, { undefined, constants } or { dereference => { address, step, kind, text } }
SV *
_interrupted()
  CODE:
    const OP *op = interrupted_op(aTHX);
    const PERL_SI *info = handler_info(aTHX);
    const values_t values = interrupted_values(info);
    dereference_t dereference;
    HV *found;
    AV *operands;
    if (!op || !info || !values.top) XSRETURN_UNDEF;
    found = newHV();
    RETVAL = newRV_noinc((SV *)found);
    (void)hv_stores(found, "op", newSVpv(PL_op_name[op->op_type], 0));
    (void)hv_stores(found, "address", newSVuv(PTR2UV(op)));
    if (uses_bytes(info)) (void)hv_stores(found, "uses_bytes", newSViv(1));
    if (op->op_type == OP_MULTICONCAT) {
        (void)hv_stores(found, "undefined", newRV_noinc((SV *)undefined_arguments(aTHX_ op, values)));
        if (op->op_private & OPpMULTICONCAT_FAKE) (void)hv_stores(found, "is_sprintf", newSViv(1));
        (void)hv_stores(found, "constants", newRV_noinc((SV *)constants_of(aTHX_ op)));
    }
    else if (has_undefined_replacement(aTHX_ op, values)) (void)hv_stores(found, "has_undefined_replacement", newSViv(1));
    else if (has_operands_on_stack(op)) store_values(aTHX_ found, op, info, values);
    else if ((operands = operands_of(aTHX_ op, values))) (void)hv_stores(found, "operands", newRV_noinc((SV *)operands));
    else if ((dereference = interrupted_dereference(aTHX_ op, info, values)).op) {
        HV *details = newHV();
        (void)hv_stores(details, "address", newSVuv(PTR2UV(dereference.op)));
        if (dereference.step >= 0) (void)hv_stores(details, "step", newSViv(dereference.step));
        (void)hv_stores(details, "kind", kind_of(aTHX_ dereference.value));
        (void)hv_stores(details, "text", text_of(aTHX_ dereference.value));
        (void)hv_stores(found, "dereference", newRV_noinc((SV *)details));
    }
  OUTPUT:
    RETVAL
