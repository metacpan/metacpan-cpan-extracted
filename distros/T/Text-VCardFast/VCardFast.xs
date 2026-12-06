#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include "vparse.h"

// hv_store to array, create if not exists - from XML::Fast 0.11
#define hv_store_aa( hv, kv, kl, sv ) \
        STMT_START { \
                SV **exists; \
                if( ( exists = hv_fetch(hv, kv, kl, 0) ) && SvROK(*exists) && (SvTYPE( SvRV(*exists) ) == SVt_PVAV) ) { \
                        AV *av = (AV *) SvRV( *exists ); \
                        av_push( av, sv ); \
                } \
                else { \
                        AV *av   = newAV(); \
                        av_push( av, sv ); \
                        (void) hv_store( hv, kv, kl, newRV_noinc( (SV *) av ), 0 ); \
                } \
        } STMT_END

/* the length to pass hv_fetch and hv_store for a name as a key: from
 * character input, negative, which marks the key as UTF-8 (as the name
 * itself is, through str_u); without that a non-ASCII name was filed
 * under its raw bytes and not found by its own name */
#define key_u(val) (is_utf8 ? -(I32)strlen(val) : (I32)strlen(val))

#define str_u(val) (!val ? newSV(0) : is_utf8 ? newSVpvn_utf8((val), strlen(val), 1) : newSVpvn((val), strlen(val)))


static HV *_card2perl(struct vparse_card *card, int is_utf8, int barekeys)
{
    struct vparse_card *sub;
    struct vparse_entry *entry;
    HV *res = newHV();
    HV *prophash = NULL;

    if (card->type) {
        prophash = newHV();
        hv_store(res, "type", 4, str_u(card->type), 0);
        hv_store(res, "properties", 10, newRV_noinc( (SV *) prophash), 0);
    }

    if (card->objects) {
        AV *objarray = newAV();
        hv_store(res, "objects", 7, newRV_noinc( (SV *) objarray), 0);
        for (sub = card->objects; sub; sub = sub->next) {
            HV *child = _card2perl(sub, is_utf8, barekeys);
            av_push(objarray, newRV_noinc( (SV *) child));
        }
    }

    /* properties outside any component have nowhere to go: drop them */
    for (entry = prophash ? card->properties : NULL; entry; entry = entry->next) {
        HV *item = newHV();

        if (entry->group)
            hv_store(item, "group", 5, str_u(entry->group), 0);

        hv_store(item, "name", 4, str_u(entry->name), 0);
        if (entry->multivalue) {
            AV *av = newAV();
            struct vparse_list *list;
            for (list = entry->v.values; list; list = list->next)
                av_push(av, str_u(list->s));
            hv_store(item, "values", 6, newRV_noinc( (SV *) av), 0);
        }
        else {
            hv_store(item, "value", 5, str_u(entry->v.value), 0);
        }

        if (entry->params) {
            struct vparse_param *param;
            HV *prop = newHV();
            for (param = entry->params; param; param = param->next) {
                if (param->value)
                    hv_store_aa(prop, param->name, key_u(param->name), str_u(param->value));
                else if (barekeys)
                    hv_store_aa(prop, param->name, key_u(param->name), newSV(0));
                else
                    hv_store_aa(prop, "type", 4, str_u(param->name));
            }
            hv_store(item, "params", 6, newRV_noinc( (SV *) prop), 0);
        }
        hv_store_aa(prophash, entry->name, key_u(entry->name), newRV_noinc( (SV *) item));
    }

    return res;
}

static void _die_error(struct vparse_state *state, int err)
{
    struct vparse_errorpos pos;
    const char *src = state->base;

    vparse_fillpos(state, &pos);
    /* everything points into src now */
    vparse_free(state);

    if (pos.startpos <= 60) {
        int len = pos.errorpos - pos.startpos;
        croak("error %s at line %d char %d: %.*s ---> %.*s <---",
          vparse_errstr(err), pos.errorline, pos.errorchar,
          pos.startpos, src, len, src + pos.startpos);
    }
    if (pos.errorpos - pos.startpos < 40) {
        int len = pos.errorpos - pos.startpos;
        croak("error %s at line %d char %d: ... %.*s ---> %.*s <---",
          vparse_errstr(err), pos.errorline, pos.errorchar,
          40 - len, src + pos.errorpos - 40,
          len, src + pos.startpos);
    }
    croak("error %s at line %d char %d: %.*s ... %.*s <--- (started at line %d char %d)",
          vparse_errstr(err), pos.errorline, pos.errorchar,
          20, src + pos.startpos,
          20, src + pos.errorpos - 20,
          pos.startline, pos.startchar);
}

static void _free_keys(struct vparse_list *list)
{
    struct vparse_list *next;

    for (; list; list = next) {
        next = list->next;
        free(list->s);
        free(list);
    }
}

/* copies the strings in an array ref option into *out; returns non-zero
 * if out of memory, with what was copied so far in *out to be freed */
static int _get_keys(SV **key, struct vparse_list **out)
{
    struct vparse_list **valp = out;

    if (SvROK(*key) && SvTYPE(SvRV(*key)) == SVt_PVAV) {
        AV *av = (AV *) SvRV( *key );
        I32 len = 0, avlen = av_len(av) + 1;
        SV **val;
        for (len = 0; len < avlen; len++) {
            val = av_fetch(av, len, 0);
            /* av_fetch gives NULL for a hole in a sparse array */
            if (val && SvOK(*val) && SvPOK(*val)) {
                struct vparse_list *item = calloc(1, sizeof(struct vparse_list));
                if (!item)
                    return -1;
                *valp = item;
                valp = &item->next;
                item->s = strdup(SvPV_nolen(*val));
                if (!item->s)
                    return -1;
            }
        }
    }

    return 0;
}

MODULE = Text::VCardFast                PACKAGE = Text::VCardFast                

SV*
_vcard2hash(src, conf)
        const char *src;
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

        r = 0;
        if ((key = hv_fetch(conf, "multival", 8, 0)) && SvTRUE(*key))
            r = _get_keys(key, &multival);

        if (!r && (key = hv_fetch(conf, "multiparam", 10, 0)) && SvTRUE(*key))
            r = _get_keys(key, &multiparam);

        if (r) {
            _free_keys(multival);
            _free_keys(multiparam);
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

        memset(&parser, 0, sizeof(struct vparse_state));
        parser.base = src;
        parser.multival = multival;
        parser.multiparam = multiparam;
        parser.barekeys = barekeys;
        parser.max_depth = max_depth;

        r = vparse_parse(&parser, only_one);
        if (r) _die_error(&parser, r);

        hash = _card2perl(parser.card, is_utf8, barekeys);

        vparse_free(&parser);

        RETVAL = newRV_noinc( (SV *) hash);
    OUTPUT:
        RETVAL

