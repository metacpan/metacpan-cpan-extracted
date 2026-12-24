#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include <stdint.h>
#include <string.h>

/*
 * Jede Zelle ist ein uint32_t (4 Byte):
 *   0                      leer / undef
 *   Bit31 = 0              Wort-Offset in die Arena (String)
 *   11xx...                Integer, 30 Bit mit Vorzeichen, direkt in der Zelle
 *   1000 0ull + 3 Byte     String bis 3 Byte direkt in der Zelle (u=UTF-8)
 *   1001 i + 27 Bit Index  Kommazahl (i=0) oder grosser Integer (i=1)
 *   1010 + 28 Bit Index    grosser String (eigener malloc-Block)
 *   1011 + 28 Bit Index    sonstiger Perl-Wert, z.B. Referenz (SV-Kopie)
 */
#define PAGE_BITS  10
#define PAGE_ROWS  (1u << PAGE_BITS)
#define PAGE_MASK  (PAGE_ROWS - 1)
#define MAX_WORDS  64                   /* bis 256 Byte je Block in der Arena */
#define MAX_COLS   65536
#define MAX_ID     0x7FFFFFFF

#define T_INLINE   0x80000000u
#define T_INT      0x40000000u
#define T_KIND     0x70000000u
#define K_STR      0x00000000u
#define K_NUM      0x10000000u
#define K_BIG      0x20000000u
#define K_SV       0x30000000u
#define NUM_IS_IV  0x08000000u
#define NUM_MASK   0x07FFFFFFu
#define BIG_MASK   0x0FFFFFFFu
#define INT_LIMIT  (1 << 29)

typedef struct {
    STRLEN len;                         /* bei freiem Slot: naechster freier */
    U8     utf8;
    char  *ptr;
} Big;

typedef union {                         /* 8 Byte */
    NV       nv;
    IV       iv;
    SV      *sv;
    uint32_t next;                      /* freier Slot: naechster Index+1 */
} Slot;

typedef struct {
    Slot      *slot;                    /* Zahlen und Perl-Werte */
    uint32_t   nslot, capslot, freeslot, liveslot;
    uint32_t   cols;
    uint32_t **pages;                   /* Seitenverzeichnis */
    size_t     npages;
    uint32_t  *arena;                   /* String-Speicher in 4-Byte-Worten */
    size_t     used, cap;               /* in Worten; Wort 0 ist reserviert */
    uint32_t   freelist[MAX_WORDS + 1]; /* freie Bloecke je Groesse */
    Big       *big;
    uint32_t   nbig, capbig, freebig;   /* freebig: Index+1, 0 = keiner */
} Store;

/* ---------- grosse Strings ---------- */

static uint32_t big_new(pTHX_ Store *s, const char *p, STRLEN len, int utf8) {
    uint32_t i;
    char *copy;
    Newx(copy, len, char);
    Copy(p, copy, len, char);
    if (s->freebig) {
        i = s->freebig - 1;
        s->freebig = (uint32_t)s->big[i].len;
    } else {
        if (s->nbig == BIG_MASK) croak("Store: zu viele grosse Strings");
        if (s->nbig == s->capbig) {
            s->capbig = s->capbig ? s->capbig * 2 : 8;
            Renew(s->big, s->capbig, Big);
        }
        i = s->nbig++;
    }
    s->big[i].len = len;
    s->big[i].utf8 = (U8)utf8;
    s->big[i].ptr = copy;
    return T_INLINE | K_BIG | i;
}

/* ---------- Arena ---------- */

/* Blockkopf: (len << 1 | utf8) in 1 oder 2 Byte */
static const char *block_read(const uint32_t *w, STRLEN *len, int *utf8) {
    const U8 *p = (const U8 *)w;
    uint32_t v = *p++;
    if (v & 0x80) v = (v & 0x7F) | ((uint32_t)*p++ << 7);
    *len = v >> 1;
    *utf8 = v & 1;
    return (const char *)p;
}

static uint32_t block_words(const uint32_t *w) {
    STRLEN len; int utf8;
    const char *p = block_read(w, &len, &utf8);
    return (uint32_t)((p - (const char *)w) + len + 3) / 4;
}

static uint32_t arena_alloc(pTHX_ Store *s, uint32_t n) {
    uint32_t off = s->freelist[n];
    if (off) {
        s->freelist[n] = s->arena[off];
        return off;
    }
    if (s->used + n > s->cap) {
        size_t cap = s->cap + s->cap / 2 + n + 1024;
        if (cap > (size_t)0x7FFFFFFF) cap = 0x7FFFFFFF;
        if (s->used + n > cap) croak("Store: Arena voll (8 GiB)");
        Renew(s->arena, cap, uint32_t);
        s->cap = cap;
    }
    off = (uint32_t)s->used;
    s->used += n;
    return off;
}

/* ---------- Zahlen und Perl-Werte ---------- */

static uint32_t slot_new(pTHX_ Store *s) {
    uint32_t i;
    if (s->freeslot) {
        i = s->freeslot - 1;
        s->freeslot = s->slot[i].next;
    } else {
        if (s->nslot > NUM_MASK) croak("Store: zu viele Zahlen/Referenzen");
        if (s->nslot == s->capslot) {
            uint32_t cap = s->capslot + s->capslot / 2 + 8;
            Renew(s->slot, cap, Slot);
            s->capslot = cap;
        }
        i = s->nslot++;
    }
    s->liveslot++;
    return i;
}

static void slot_release(Store *s, uint32_t i) {
    s->slot[i].next = s->freeslot;
    s->freeslot = i + 1;
    s->liveslot--;
}

/* ---------- Zellen ---------- */

static void cell_release(pTHX_ Store *s, uint32_t c) {
    if (!c) return;
    if (!(c & T_INLINE)) {
        uint32_t n = block_words(s->arena + c);
        s->arena[c] = s->freelist[n];
        s->freelist[n] = c;
    } else if (!(c & T_INT) && (c & T_KIND) == K_BIG) {
        uint32_t i = c & BIG_MASK;
        Safefree(s->big[i].ptr);
        s->big[i].ptr = NULL;
        s->big[i].len = s->freebig;
        s->freebig = i + 1;
    } else if (!(c & T_INT) && (c & T_KIND) == K_NUM) {
        slot_release(s, c & NUM_MASK);
    } else if (!(c & T_INT) && (c & T_KIND) == K_SV) {
        uint32_t i = c & BIG_MASK;
        /* erst spaeter freigeben: DESTROY darf den Store nicht mitten im
           Umbau erwischen */
        sv_2mortal(s->slot[i].sv);
        slot_release(s, i);
    }
}

static uint32_t cell_from_string(pTHX_ Store *s, const char *p, STRLEN len, int utf8) {
    uint32_t v, n, off;
    U8 *d;
    if (len <= 3) {
        uint32_t c = T_INLINE | K_STR | ((uint32_t)utf8 << 26) | ((uint32_t)len << 24);
        STRLEN i;
        for (i = 0; i < len; i++) c |= (uint32_t)(U8)p[i] << (8 * i);
        return c;
    }
    if (len > MAX_WORDS * 4 - 2)
        return big_new(aTHX_ s, p, len, utf8);
    v = ((uint32_t)len << 1) | (uint32_t)utf8;
    n = (uint32_t)(len + (v < 0x80 ? 1 : 2) + 3) / 4;
    off = arena_alloc(aTHX_ s, n);
    d = (U8 *)(s->arena + off);
    if (v < 0x80) {
        *d++ = (U8)v;
    } else {
        *d++ = (U8)(v | 0x80);
        *d++ = (U8)(v >> 7);
    }
    Copy(p, d, len, U8);
    return off;
}

static uint32_t *cell_find(const Store *s, IV id, uint32_t col) {
    size_t page;
    if (id < 0 || id > MAX_ID) return NULL;
    page = (size_t)id >> PAGE_BITS;
    if (page >= s->npages || !s->pages[page]) return NULL;
    return s->pages[page] + ((size_t)id & PAGE_MASK) * s->cols + col;
}

static uint32_t *cell_make(pTHX_ Store *s, IV id, uint32_t col) {
    size_t page;
    if (id < 0 || id > MAX_ID)
        croak("Store: id %" IVdf " ausserhalb von 0..%d", id, MAX_ID);
    page = (size_t)id >> PAGE_BITS;
    if (page >= s->npages) {
        size_t n = s->npages ? s->npages * 2 : 16;
        if (n <= page) n = page + 1;
        Renew(s->pages, n, uint32_t *);
        Zero(s->pages + s->npages, n - s->npages, uint32_t *);
        s->npages = n;
    }
    if (!s->pages[page])
        Newxz(s->pages[page], (size_t)PAGE_ROWS * s->cols, uint32_t);
    return s->pages[page] + ((size_t)id & PAGE_MASK) * s->cols + col;
}

/* ---------- Lebenszyklus (an den Perl-Skalar gebunden) ---------- */

static int store_free(pTHX_ SV *sv, MAGIC *mg) {
    Store *s = (Store *)mg->mg_ptr;
    size_t i;
    PERL_UNUSED_ARG(sv);
    if (!s) return 0;
    mg->mg_ptr = NULL;
    for (i = 0; i < s->npages; i++) {
        size_t j, cells = (size_t)PAGE_ROWS * s->cols;
        if (!s->pages[i]) continue;
        for (j = 0; j < cells; j++) {
            uint32_t c = s->pages[i][j];
            if ((c & T_INLINE) && !(c & T_INT) && (c & T_KIND) == K_SV)
                SvREFCNT_dec(s->slot[c & BIG_MASK].sv);
        }
        Safefree(s->pages[i]);
    }
    Safefree(s->slot);
    for (i = 0; i < s->nbig; i++) Safefree(s->big[i].ptr);
    Safefree(s->pages);
    Safefree(s->arena);
    Safefree(s->big);
    Safefree(s);
    return 0;
}

#ifdef USE_ITHREADS
/* Neue Threads bekommen keinen Zeiger: kein doppeltes free() */
static int store_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param) {
    PERL_UNUSED_ARG(param);
    mg->mg_ptr = NULL;
    return 0;
}
#  define STORE_DUP store_dup
#else
#  define STORE_DUP NULL
#endif

static MGVTBL store_vtbl = { 0, 0, 0, 0, store_free, 0, STORE_DUP, 0 };

static Store *get_self(pTHX_ SV *obj) {
    /* mg_findext darf nur Skalare ab SVt_PVMG sehen */
    MAGIC *mg = SvROK(obj) && SvTYPE(SvRV(obj)) >= SVt_PVMG
        ? mg_findext(SvRV(obj), PERL_MAGIC_ext, &store_vtbl) : NULL;
    if (!mg) croak("Kein Store::Indexed::XS Objekt");
    if (!mg->mg_ptr) croak("Store ist in diesem Thread nicht verfuegbar");
    return (Store *)mg->mg_ptr;
}

static void check_col(pTHX_ const Store *s, IV col) {
    if (col < 0 || col >= (IV)s->cols)
        croak("Store: Spalte %" IVdf " ungueltig", col);
}

/* ---------- Operationen ---------- */

/* String und Zahl widersprechen sich (z.B. $!): dann beides aufheben */
static int is_dualvar(pTHX_ SV *val, const char *p, STRLEN len) {
    SV *text;
    if (!SvIOK(val) && !SvNOK(val)) return 0;
    text = newSVpvn_flags(p, len, SVs_TEMP);
    if (!looks_like_number(text)) return 1;
    return SvNV(text) != (SvNOK(val) ? SvNVX(val)
                          : SvIsUV(val) ? (NV)SvUVX(val) : (NV)SvIVX(val));
}

static void do_set(pTHX_ SV *obj, IV id, IV col, SV *val) {
    Store *s;
    const char *p = NULL;
    STRLEN len = 0;
    int utf8 = 0;
    IV iv = 0;
    NV nv = 0;
    SV *copy = NULL;
    enum { V_UNDEF, V_INT, V_NV, V_STR, V_SV } kind;
    uint32_t *cell, c, i;

    /* Erst den Wert lesen: tie/overload kann Perl-Code ausfuehren */
    if (val) SvGETMAGIC(val);
    if (!val || !SvOK(val)) {
        kind = V_UNDEF;
    } else if (SvROK(val) || isGV_with_GP(val) || SvVOK(val)
#ifdef SvIsBOOL
               || SvIsBOOL(val)
#endif
               ) {
        kind = V_SV;
    } else if (SvPOK(val)) {
        p = SvPV_nomg_const(val, len);
        utf8 = SvUTF8(val) ? 1 : 0;
        kind = is_dualvar(aTHX_ val, p, len) ? V_SV : V_STR;
    } else if (SvIOK(val) && !SvIsUV(val)) {
        kind = V_INT;
        iv = SvIVX(val);
    } else if (SvNOK(val) && !SvIOK(val)) {
        kind = V_NV;
        nv = SvNVX(val);
    } else {
        kind = V_SV;                        /* z.B. vorzeichenlos */
    }
    if (kind == V_SV) {
        copy = sv_newmortal();
        sv_setsv_flags(copy, val, SV_NOSTEAL);
    }

    s = get_self(aTHX_ obj);
    check_col(aTHX_ s, col);
    if (kind == V_UNDEF) {                  /* undef = Zelle leeren */
        if (id < 0 || id > MAX_ID)
            croak("Store: id %" IVdf " ausserhalb von 0..%d", id, MAX_ID);
        cell = cell_find(s, id, (uint32_t)col);
        if (cell) {
            cell_release(aTHX_ s, *cell);
            *cell = 0;
        }
        return;
    }
    cell = cell_make(aTHX_ s, id, (uint32_t)col);

    /* Alten Block zuerst freigeben, damit er sofort wiederverwendet wird */
    cell_release(aTHX_ s, *cell);
    *cell = 0;
    if (kind == V_STR) {
        c = cell_from_string(aTHX_ s, p, len, utf8);
    } else if (kind == V_INT && iv >= -INT_LIMIT && iv < INT_LIMIT) {
        c = T_INLINE | T_INT | ((uint32_t)iv & (T_INT - 1));
    } else {
        i = slot_new(aTHX_ s);
        if (kind == V_INT) {
            s->slot[i].iv = iv;
            c = T_INLINE | K_NUM | NUM_IS_IV | i;
        } else if (kind == V_NV) {
            s->slot[i].nv = nv;
            c = T_INLINE | K_NUM | i;
        } else {
            s->slot[i].sv = SvREFCNT_inc_simple_NN(copy);
            c = T_INLINE | K_SV | i;
        }
    }
    *cell = c;
}

/* Schreibt den Wert nach targ; liefert targ oder undef */
static SV *do_get(pTHX_ const Store *s, IV id, uint32_t col, SV *targ) {
    const uint32_t *cell = cell_find(s, id, col);
    uint32_t c = cell ? *cell : 0;
    const char *p;
    char tmp[3];
    STRLEN len;
    int utf8;

    if (!c) return &PL_sv_undef;
    if (!(c & T_INLINE)) {
        p = block_read(s->arena + c, &len, &utf8);
    } else if (c & T_INT) {
        IV v = (IV)(c & (T_INT - 1));
        if (v >= INT_LIMIT) v -= 2 * (IV)INT_LIMIT;
        sv_setiv(targ, v);
        SvSETMAGIC(targ);
        return targ;
    } else if ((c & T_KIND) == K_STR) {
        STRLEN i;
        len = (c >> 24) & 3;
        utf8 = (c >> 26) & 1;
        for (i = 0; i < len; i++) tmp[i] = (char)(c >> (8 * i));
        p = tmp;
    } else if ((c & T_KIND) == K_BIG) {
        const Big *b = s->big + (c & BIG_MASK);
        p = b->ptr;
        len = b->len;
        utf8 = b->utf8;
    } else if ((c & T_KIND) == K_NUM) {
        const Slot *n = s->slot + (c & NUM_MASK);
        if (c & NUM_IS_IV) sv_setiv(targ, n->iv);
        else               sv_setnv(targ, n->nv);
        SvSETMAGIC(targ);
        return targ;
    } else {
        /* eigene Kopie, damit targ keine Referenz festhaelt */
        return sv_mortalcopy(s->slot[c & BIG_MASK].sv);
    }
    sv_setpvn(targ, p, len);
    if (utf8) SvUTF8_on(targ); else SvUTF8_off(targ);
    SvSETMAGIC(targ);
    return targ;
}

/* Packt die Arena dicht und gibt leere Seiten frei */
static void do_compact(pTHX_ Store *s) {
    uint32_t *fresh;
    size_t used = 1, i, j, cells = (size_t)PAGE_ROWS * s->cols;

    Newx(fresh, s->used ? s->used : 1, uint32_t);
    fresh[0] = 0;
    for (i = 0; i < s->npages; i++) {
        uint32_t *page = s->pages[i];
        int live = 0;
        if (!page) continue;
        for (j = 0; j < cells; j++) {
            uint32_t c = page[j], n;
            if (!c) continue;
            live = 1;
            if (c & T_INLINE) continue;
            n = block_words(s->arena + c);
            Copy(s->arena + c, fresh + used, n, uint32_t);
            page[j] = (uint32_t)used;
            used += n;
        }
        if (!live) {
            Safefree(page);
            s->pages[i] = NULL;
        }
    }
    for (i = 0; i < s->nbig && !s->big[i].ptr; i++) ;
    if (i == s->nbig) {                 /* kein grosser String mehr aktiv */
        Safefree(s->big);
        s->big = NULL;
        s->nbig = s->capbig = s->freebig = 0;
    }
    if (!s->liveslot) {
        Safefree(s->slot);
        s->slot = NULL;
        s->nslot = s->capslot = s->freeslot = 0;
    }
    Renew(fresh, used, uint32_t);
    Safefree(s->arena);
    s->arena = fresh;
    s->used = s->cap = used;
    Zero(s->freelist, MAX_WORDS + 1, uint32_t);
}

/* ---------- Accessoren: eine C-Funktion je Art, Spalte steckt in der CV ---------- */

XS(acc_set) {
    dXSARGS;
    dXSI32;
    if (items < 2) croak("Aufruf: $store->set_NAME($id, $value)");
    do_set(aTHX_ ST(0), SvIV(ST(1)), ix,
           items > 2 ? ST(2) : NULL);
    /* wie PP: der zugewiesene Wert ist das Ergebnis */
    ST(0) = items > 2 ? ST(2) : &PL_sv_undef;
    XSRETURN(1);
}

XS(acc_get) {
    dXSARGS;
    dXSI32;
    Store *s;
    if (items < 2) croak("Aufruf: $store->get_NAME($id)");
    {
        dXSTARG;
        IV id = SvIV(ST(1));
        s = get_self(aTHX_ ST(0));
        check_col(aTHX_ s, ix);
        ST(0) = do_get(aTHX_ s, id, (uint32_t)ix, TARG);
    }
    XSRETURN(1);
}

XS(acc_exists) {
    dXSARGS;
    dXSI32;
    Store *s;
    IV id;
    uint32_t *cell;
    if (items != 2) croak("Aufruf: $store->exists_NAME($id)");
    id = SvIV(ST(1));
    s = get_self(aTHX_ ST(0));
    check_col(aTHX_ s, ix);
    cell = cell_find(s, id, (uint32_t)ix);
    ST(0) = boolSV(cell && *cell);
    XSRETURN(1);
}

XS(acc_delete) {
    dXSARGS;
    dXSI32;
    Store *s;
    IV id;
    uint32_t *cell;
    if (items != 2) croak("Aufruf: $store->delete_NAME($id)");
    id = SvIV(ST(1));
    s = get_self(aTHX_ ST(0));
    check_col(aTHX_ s, ix);
    cell = cell_find(s, id, (uint32_t)ix);
    if (cell) {
        cell_release(aTHX_ s, *cell);
        *cell = 0;
    }
    XSRETURN_EMPTY;
}

static void add_accessor(pTHX_ const char *pkg, const char *op, const char *key,
                         XSUBADDR_t fn, I32 col) {
    SV *name = sv_2mortal(newSVpvf("%s::%s_%s", pkg, op, key));
    CV *cv = newXS(SvPV_nolen(name), fn, __FILE__);
    CvXSUBANY(cv).any_i32 = col;
}

MODULE = Store::Indexed::XS  PACKAGE = Store::Indexed::XS

PROTOTYPES: DISABLE

SV *
_new(IV cols)
    CODE:
    {
        Store *s;
        SV *inner;
        if (cols < 1 || cols > MAX_COLS)
            croak("Store: Spaltenzahl muss 1..%d sein", MAX_COLS);
        Newxz(s, 1, Store);
        s->cols = (uint32_t)cols;
        s->used = 1;
        inner = newSV_type(SVt_PVMG);
        {
            MAGIC *mg = sv_magicext(inner, NULL, PERL_MAGIC_ext, &store_vtbl,
                                    (const char *)s, 0);
#ifdef USE_ITHREADS
            mg->mg_flags |= MGf_DUP;
#else
            PERL_UNUSED_VAR(mg);
#endif
        }
        RETVAL = newRV_noinc(inner);
    }
    OUTPUT:
        RETVAL

void
_install(const char *pkg, const char *key, I32 col)
    CODE:
        add_accessor(aTHX_ pkg, "get",    key, acc_get,    col);
        add_accessor(aTHX_ pkg, "set",    key, acc_set,    col);
        add_accessor(aTHX_ pkg, "exists", key, acc_exists, col);
        add_accessor(aTHX_ pkg, "delete", key, acc_delete, col);

void
compact(SV *obj)
    CODE:
        do_compact(aTHX_ get_self(aTHX_ obj));

UV
memory_bytes(SV *obj)
    CODE:
    {
        Store *s = get_self(aTHX_ obj);
        size_t i;
        UV sum = sizeof(Store) + s->npages * sizeof(uint32_t *)
               + s->cap * sizeof(uint32_t) + s->capbig * sizeof(Big)
               + s->capslot * sizeof(Slot);
        for (i = 0; i < s->npages; i++)
            if (s->pages[i]) sum += (UV)PAGE_ROWS * s->cols * sizeof(uint32_t);
        for (i = 0; i < s->nbig; i++)
            if (s->big[i].ptr) sum += s->big[i].len;
        RETVAL = sum;
    }
    OUTPUT:
        RETVAL
