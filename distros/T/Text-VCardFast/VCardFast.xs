/* every function here takes the interpreter as an argument (pTHX), so no
 * Perl call has to look it up from thread-local storage */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include "vparse.h"

/* the hash values of the constant keys, worked out once per parse
 * instead of once per store */
struct keyhashes {
    U32 type, properties, objects, group, name, values, value, params;
};

static void _keyhashes(pTHX_ struct keyhashes *kh)
{
    PERL_HASH(kh->type, "type", 4);
    PERL_HASH(kh->properties, "properties", 10);
    PERL_HASH(kh->objects, "objects", 7);
    PERL_HASH(kh->group, "group", 5);
    PERL_HASH(kh->name, "name", 4);
    PERL_HASH(kh->values, "values", 6);
    PERL_HASH(kh->value, "value", 5);
    PERL_HASH(kh->params, "params", 6);
}

/* push sv onto the array under key in hv, making the array if it is not
 * there yet: one hash lookup either way */
static void _push_aa(pTHX_ HV *hv, const char *key, I32 klen, U32 hash, SV *sv)
{
    SV **svp = (SV **) hv_common_key_len(hv, key, klen,
                                         HV_FETCH_JUST_SV | HV_FETCH_LVALUE,
                                         NULL, hash);
    AV *av;

    /* every slot in these hashes is made here, so it is either new
     * (an empty SV) or a reference to an array */
    if (SvROK(*svp)) {
        av = (AV *) SvRV(*svp);
    }
    else {
        /* the new slot: make it the reference in place */
        av = newAV();
        sv_upgrade(*svp, SVt_IV);
        SvRV_set(*svp, (SV *) av);
        SvROK_on(*svp);
    }
    av_push(av, sv);
}

/* the length to pass hv_fetch and hv_store for a name as a key: from
 * character input, negative, which marks the key as UTF-8 (as the name
 * itself is, through str_u); without that a non-ASCII name was filed
 * under its raw bytes and not found by its own name */
#define key_u(val) (is_utf8 ? -(I32)strlen(val) : (I32)strlen(val))

#define str_u(val) (!val ? newSV(0) : is_utf8 ? newSVpvn_utf8((val), strlen(val), 1) : newSVpvn((val), strlen(val)))
/* the same, for a string whose length the parser kept */
#define strn_u(val, len) (is_utf8 ? newSVpvn_utf8((val), (len), 1) : newSVpvn((val), (len)))


static HV *_card2perl(pTHX_ struct vparse_card *card, int is_utf8, int barekeys,
                      const struct keyhashes *kh)
{
    struct vparse_card *sub;
    struct vparse_entry *entry;
    HV *res = newHV();
    HV *prophash = NULL;

    if (card->type) {
        prophash = newHV();
        (void) hv_store(res, "type", 4, str_u(card->type), kh->type);
        (void) hv_store(res, "properties", 10, newRV_noinc( (SV *) prophash), kh->properties);
    }

    if (card->objects) {
        AV *objarray = newAV();
        (void) hv_store(res, "objects", 7, newRV_noinc( (SV *) objarray), kh->objects);
        for (sub = card->objects; sub; sub = sub->next) {
            HV *child = _card2perl(aTHX_ sub, is_utf8, barekeys, kh);
            av_push(objarray, newRV_noinc( (SV *) child));
        }
    }

    /* properties outside any component have nowhere to go: drop them */
    for (entry = prophash ? card->properties : NULL; entry; entry = entry->next) {
        HV *item = newHV();

        if (entry->group)
            (void) hv_store(item, "group", 5, str_u(entry->group), kh->group);

        (void) hv_store(item, "name", 4, str_u(entry->name), kh->name);
        if (entry->multivalue) {
            AV *av = newAV();
            struct vparse_list *list;
            for (list = entry->v.values; list; list = list->next)
                av_push(av, strn_u(list->s, list->len));
            (void) hv_store(item, "values", 6, newRV_noinc( (SV *) av), kh->values);
        }
        else {
            (void) hv_store(item, "value", 5, strn_u(entry->v.value, entry->valuelen), kh->value);
        }

        if (entry->params) {
            struct vparse_param *param;
            HV *prop = newHV();
            for (param = entry->params; param; param = param->next) {
                if (param->value)
                    _push_aa(aTHX_ prop, param->name, key_u(param->name), 0, strn_u(param->value, param->valuelen));
                else if (barekeys)
                    _push_aa(aTHX_ prop, param->name, key_u(param->name), 0, newSV(0));
                else
                    _push_aa(aTHX_ prop, "type", 4, kh->type, str_u(param->name));
            }
            (void) hv_store(item, "params", 6, newRV_noinc( (SV *) prop), kh->params);
        }
        _push_aa(aTHX_ prophash, entry->name, key_u(entry->name), 0, newRV_noinc( (SV *) item));
    }

    return res;
}

static void _die_error(pTHX_ struct vparse_state *state, int err)
{
    struct vparse_errorpos pos;
    const char *src = state->base;

    vparse_fillpos(state, &pos);
    /* everything points into src now */
    vparse_free(state);

    /* each form quotes a bounded amount of the input: the item an error
     * is in can be as long as the input itself (a whole card, for a
     * mismatched END), and the message is logged */
    /* (the lengths given to %.*s are ints, each bounded by its test) */
    if (pos.startpos <= 60 && pos.errorpos - pos.startpos <= 120) {
        int len = (int)(pos.errorpos - pos.startpos);
        croak("error %s at line %" UVuf " char %" UVuf ": %.*s ---> %.*s <---",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          (int)pos.startpos, src, len, src + pos.startpos);
    }
    if (pos.errorpos - pos.startpos < 40) {
        int len = (int)(pos.errorpos - pos.startpos);
        croak("error %s at line %" UVuf " char %" UVuf ": ... %.*s ---> %.*s <---",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          40 - len, src + pos.errorpos - 40,
          len, src + pos.startpos);
    }
    croak("error %s at line %" UVuf " char %" UVuf ": %.*s ... %.*s <--- (started at line %" UVuf " char %" UVuf ")",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          20, src + pos.startpos,
          20, src + pos.errorpos - 20,
          (UV)pos.startline, (UV)pos.startchar);
}

/* copies the strings in an array ref option into *out; returns non-zero
 * if out of memory, with what was copied so far in *out to be freed */
static int _get_keys(pTHX_ SV **key, struct vparse_list **out)
{
    struct vparse_list **valp = out;

    if (SvROK(*key) && SvTYPE(SvRV(*key)) == SVt_PVAV) {
        AV *av = (AV *) SvRV( *key );
        SSize_t len = 0, avlen = av_len(av) + 1;
        SV **val;
        for (len = 0; len < avlen; len++) {
            val = av_fetch(av, len, 0);
            /* av_fetch gives NULL for a hole in a sparse array */
            if (val && SvOK(*val) && SvPOK(*val)) {
                if (vparse_add_list(&valp, SvPV_nolen(*val)))
                    return -1;
            }
        }
    }

    return 0;
}

MODULE = Text::VCardFast                PACKAGE = Text::VCardFast                

SV*
_vcard2hash(srcsv, conf)
        SV *srcsv;
        HV *conf;
    PROTOTYPE: $$
    CODE:
        HV *hash;
        struct vparse_state parser;
        struct vparse_list *multival = NULL;
        struct vparse_list *multiparam = NULL;
        int is_utf8 = 0;
        int barekeys = 0;
        int only_one = 0;
        int max_depth = 0;
        int r;
        SV **key;
        STRLEN srclen;
        const char *src = SvPV(srcsv, srclen);
        const char *cr;

        r = 0;
        if ((key = hv_fetch(conf, "multival", 8, 0)) && SvTRUE(*key))
            r = _get_keys(aTHX_ key, &multival);

        if (!r && (key = hv_fetch(conf, "multiparam", 10, 0)) && SvTRUE(*key))
            r = _get_keys(aTHX_ key, &multiparam);

        if (r) {
            vparse_free_list(multival);
            vparse_free_list(multiparam);
            croak("error %s", vparse_errstr(PE_NOMEM));
        }

        if ((key = hv_fetch(conf, "is_utf8", 7, 0)) && SvTRUE(*key))
            is_utf8 = 1;

        if ((key = hv_fetch(conf, "barekeys", 8, 0)) && SvTRUE(*key))
            barekeys = 1;

        if ((key = hv_fetch(conf, "only_one", 8, 0)) && SvTRUE(*key))
            only_one = 1;

        /* clamped while still an IV: an int could wrap a huge one round
         * to something small (vparse_parse clamps the rest) */
        if ((key = hv_fetch(conf, "max_depth", 9, 0)) && SvOK(*key)) {
            IV iv = SvIV(*key);
            max_depth = iv > VPARSE_HARD_MAX_DEPTH ? VPARSE_HARD_MAX_DEPTH
                      : iv < 0 ? 0 : (int)iv;
        }

        /* A CR means nothing to the parser (vparse.c skips it nearly
         * everywhere, but not between a newline and the space or tab that
         * makes it a fold), so take every one out before it reads the
         * input; or, for the cr_is_eol option (input whose lines end in
         * CR alone), turn each into a newline.  Into a copy, freed with
         * the scope however the parse ends.
         *
         * The parser reads up to a NUL, so the input is also copied
         * unless it is known to have one after it: in srcsv's own buffer.
         * A buffer srcsv doesn't own (SvLEN 0: a string mapped from a
         * file, say) may end at an unmapped page. */
        cr = memchr(src, '\r', srclen);
        if (cr || !(SvPOKp(srcsv) && SvPVX_const(srcsv) == src
                    && SvLEN(srcsv) > srclen && !src[srclen])) {
            SV *copy = sv_2mortal(newSV(srclen + 1));
            char *out = SvPVX(copy);
            const char *end = src + srclen;
            int cr_is_eol = cr && (key = hv_fetch(conf, "cr_is_eol", 9, 0)) && SvTRUE(*key);

            if (!cr || cr_is_eol) {
                memcpy(out, src, srclen);
                if (cr_is_eol) {
                    char *q;
                    for (q = out + (cr - src); q < out + srclen; q++)
                        if (*q == '\r')
                            *q = '\n';
                }
                out += srclen;
            }
            else {
                const char *p = src;
                while (cr) {
                    memcpy(out, p, cr - p);
                    out += cr - p;
                    p = cr + 1;
                    cr = memchr(p, '\r', end - p);
                }
                memcpy(out, p, end - p);
                out += end - p;
            }
            *out = '\0';
            src = SvPVX(copy);
        }

        memset(&parser, 0, sizeof(struct vparse_state));
        parser.base = src;
        parser.multival = multival;
        parser.multiparam = multiparam;
        parser.barekeys = barekeys;
        parser.max_depth = max_depth;

        r = vparse_parse(&parser, only_one);
        if (r) _die_error(aTHX_ &parser, r);

        {
            struct keyhashes kh;
            _keyhashes(aTHX_ &kh);
            hash = _card2perl(aTHX_ parser.card, is_utf8, barekeys, &kh);
        }

        vparse_free(&parser);

        RETVAL = newRV_noinc( (SV *) hash);
    OUTPUT:
        RETVAL

