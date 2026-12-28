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

/* input as an error quotes it: anything but printable ASCII as \x{..}, as
 * _escape in VCardFast.pm does */
static SV *_escape(pTHX_ const char *s, size_t len)
{
    SV *out = sv_2mortal(newSVpvn("", 0));
    const char *end = s + len;

    for (; s < end; s++) {
        if (*s >= 0x20 && *s <= 0x7e)
            sv_catpvn(out, s, 1);
        else
            sv_catpvf(out, "\\x{%x}", (unsigned)(unsigned char)*s);
    }
    return out;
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
    if (pos.startpos <= 60 && pos.errorpos - pos.startpos <= 120) {
        size_t len = pos.errorpos - pos.startpos;
        croak("error %s at line %" UVuf " char %" UVuf ": %" SVf " ---> %" SVf " <---",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          SVfARG(_escape(aTHX_ src, pos.startpos)),
          SVfARG(_escape(aTHX_ src + pos.startpos, len)));
    }
    if (pos.errorpos - pos.startpos < 40) {
        size_t len = pos.errorpos - pos.startpos;
        croak("error %s at line %" UVuf " char %" UVuf ": ... %" SVf " ---> %" SVf " <---",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          SVfARG(_escape(aTHX_ src + pos.errorpos - 40, 40 - len)),
          SVfARG(_escape(aTHX_ src + pos.startpos, len)));
    }
    croak("error %s at line %" UVuf " char %" UVuf ": %" SVf " ... %" SVf " <--- (started at line %" UVuf " char %" UVuf ")",
          vparse_errstr(err), (UV)pos.errorline, (UV)pos.errorchar,
          SVfARG(_escape(aTHX_ src + pos.startpos, 20)),
          SVfARG(_escape(aTHX_ src + pos.errorpos - 20, 20)),
          (UV)pos.startline, (UV)pos.startchar);
}

/* copies the strings in an array ref option into *out, encoded as the input
 * is, to compare with its names; returns non-zero if out of memory, with
 * what was copied so far in *out to be freed */
static int _get_keys(pTHX_ SV **key, struct vparse_list **out, int is_utf8)
{
    struct vparse_list **valp = out;

    if (SvROK(*key) && SvTYPE(SvRV(*key)) == SVt_PVAV) {
        AV *av = (AV *) SvRV( *key );
        SSize_t len = 0, avlen = av_len(av) + 1;
        SV **val;
        for (len = 0; len < avlen; len++) {
            val = av_fetch(av, len, 0);
            /* av_fetch gives NULL for a hole in a sparse array */
            if (val) {
                /* the copy fetches a tied value, once */
                SV *name = sv_mortalcopy(*val);
                STRLEN namelen;
                const char *s;
                if (!SvOK(name))
                    continue;
                s = SvPV(name, namelen);
                name = newSVpvn_flags(s, namelen, SVs_TEMP | SvUTF8(name));
                if (is_utf8)
                    sv_utf8_upgrade(name);
                else if (!sv_utf8_downgrade(name, 1))
                    continue; /* no name in bytes can match it */
                if (vparse_add_list(&valp, SvPV_nolen(name)))
                    return -1;
            }
        }
    }

    return 0;
}

static void _free_parser(pTHX_ void *parser)
{
    vparse_free((struct vparse_state *) parser);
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
        int is_utf8 = 0;
        int only_one = 0;
        int cr_is_eol = 0;
        int r;
        SV **key;
        STRLEN srclen;
        const char *src;
        const char *cr;

        /* reading an option can run Perl code (an overloaded or tied
         * value), which can die: the scope frees the parser then */
        ENTER;
        memset(&parser, 0, sizeof(struct vparse_state));
        SAVEDESTRUCTOR_X(_free_parser, &parser);

        if ((key = hv_fetch(conf, "is_utf8", 7, 0)) && SvTRUE(*key))
            is_utf8 = 1;

        r = 0;
        if ((key = hv_fetch(conf, "multival", 8, 0)) && SvTRUE(*key))
            r = _get_keys(aTHX_ key, &parser.multival, is_utf8);

        if (!r && (key = hv_fetch(conf, "multiparam", 10, 0)) && SvTRUE(*key))
            r = _get_keys(aTHX_ key, &parser.multiparam, is_utf8);

        if (r)
            croak("error %s", vparse_errstr(PE_NOMEM));

        if ((key = hv_fetch(conf, "barekeys", 8, 0)) && SvTRUE(*key))
            parser.barekeys = 1;

        if ((key = hv_fetch(conf, "only_one", 8, 0)) && SvTRUE(*key))
            only_one = 1;

        if ((key = hv_fetch(conf, "cr_is_eol", 9, 0)) && SvTRUE(*key))
            cr_is_eol = 1;

        /* clamped while still an IV: an int could wrap a huge one round
         * to something small (vparse_parse clamps the rest) */
        if ((key = hv_fetch(conf, "max_depth", 9, 0)) && SvOK(*key)) {
            IV iv = SvIV(*key);
            parser.max_depth = iv > VPARSE_HARD_MAX_DEPTH ? VPARSE_HARD_MAX_DEPTH
                             : iv < 0 ? 0 : (int)iv;
        }

        /* after the options: the code they run can change srcsv, and free
         * the buffer this points into */
        src = SvPV(srcsv, srclen);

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

            if (!cr || cr_is_eol) {
                memcpy(out, src, srclen);
                if (cr) {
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

        parser.base = src;

        r = vparse_parse(&parser, only_one);
        if (r) _die_error(aTHX_ &parser, r);

        {
            struct keyhashes kh;
            _keyhashes(aTHX_ &kh);
            hash = _card2perl(aTHX_ parser.card, is_utf8, parser.barekeys, &kh);
        }

        LEAVE;

        RETVAL = newRV_noinc( (SV *) hash);
    OUTPUT:
        RETVAL

