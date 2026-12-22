#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"

#include "hexgrid_core.h"

static int
extract_hex_oddr(pTHX_ SV *sv, HexOddr *out, int do_croak, const char *method)
{
    AV *av;
    SV **col_svp;
    SV **row_svp;

    if (!sv || !SvROK(sv) ||
        !sv_derived_from(sv, "Math::Geometry::HexGrid::Hex") ||
        SvTYPE(SvRV(sv)) != SVt_PVAV) {
        if (do_croak)
            croak("%s called on invalid Math::Geometry::HexGrid::Hex object", method);
        return 0;
    }

    av = (AV *)SvRV(sv);
    col_svp = av_fetch(av, 0, 0);
    row_svp = av_fetch(av, 1, 0);
    if (!col_svp || !*col_svp || !row_svp || !*row_svp) {
        if (do_croak)
            croak("%s called on invalid Math::Geometry::HexGrid::Hex object", method);
        return 0;
    }

    out->col = (int)SvIV(*col_svp);
    out->row = (int)SvIV(*row_svp);
    return 1;
}

MODULE = Math::Geometry::HexGrid    PACKAGE = Math::Geometry::HexGrid

PROTOTYPES: DISABLE

void
oddr_to_cube(int col, int row)
    PREINIT:
        HexOddr o;
        HexCube c;
    PPCODE:
        o.col = col;
        o.row = row;
        c = hex_oddr_to_cube(o);
        EXTEND(SP, 3);
        PUSHs(sv_2mortal(newSViv(c.q)));
        PUSHs(sv_2mortal(newSViv(c.r)));
        PUSHs(sv_2mortal(newSViv(c.s)));
        XSRETURN(3);

void
cube_to_oddr(int q, int r, int s)
    PREINIT:
        HexCube c;
        HexOddr o;
    PPCODE:
        c.q = q;
        c.r = r;
        c.s = s;
        o = hex_cube_to_oddr(c);
        EXTEND(SP, 2);
        PUSHs(sv_2mortal(newSViv(o.col)));
        PUSHs(sv_2mortal(newSViv(o.row)));
        XSRETURN(2);

int
hex_distance(int col1, int row1, int col2, int row2)
    PREINIT:
        HexOddr a;
        HexOddr b;
    CODE:
        a.col = col1;
        a.row = row1;
        b.col = col2;
        b.row = row2;
        RETVAL = hex_distance(a, b);
    OUTPUT:
        RETVAL

bool
hex_is_collinear(int col1, int row1, int col2, int row2)
    PREINIT:
        HexOddr a;
        HexOddr b;
    CODE:
        a.col = col1;
        a.row = row1;
        b.col = col2;
        b.row = row2;
        RETVAL = hex_is_collinear(a, b) ? TRUE : FALSE;
    OUTPUT:
        RETVAL

void
hex_neighbor(int col, int row, int dir_index)
    PREINIT:
        HexOddr o;
        HexOddr nb;
    PPCODE:
        o.col = col;
        o.row = row;
        nb = hex_neighbor(o, dir_index);
        EXTEND(SP, 2);
        PUSHs(sv_2mortal(newSViv(nb.col)));
        PUSHs(sv_2mortal(newSViv(nb.row)));
        XSRETURN(2);

void
hex_neighbors(int col, int row)
    PREINIT:
        HexOddr o;
        HexOddr nbs[6];
        int i;
    PPCODE:
        o.col = col;
        o.row = row;
        hex_neighbors(o, nbs);

        EXTEND(SP, 6);
        for (i = 0; i < 6; i++) {
            AV *av = newAV();
            av_extend(av, 1);
            av_push(av, newSViv(nbs[i].col));
            av_push(av, newSViv(nbs[i].row));
            PUSHs(sv_2mortal(newRV_noinc((SV *)av)));
        }
        XSRETURN(6);

void
hex_collinear_ray(int col1, int row1, int col2, int row2, int max_length = 100)
    PREINIT:
        HexOddr from;
        HexOddr to;
        HexOddr stack_buf[128];
        HexOddr *buf;
        int dist;
        int alloc_len;
        int count;
        int i;
    PPCODE:
        from.col = col1;
        from.row = row1;
        to.col   = col2;
        to.row   = row2;

        if (max_length <= 0 || !hex_is_collinear(from, to))
            XSRETURN_EMPTY;

        dist = hex_distance(from, to);
        if (dist <= 0)
            XSRETURN_EMPTY;

        alloc_len = dist < max_length ? dist : max_length;
        if (alloc_len <= 128) {
            buf = stack_buf;
        } else {
            Newx(buf, alloc_len, HexOddr);
        }

        count = hex_collinear_ray(from, to, buf, alloc_len);
        if (count <= 0) {
            if (buf != stack_buf)
                Safefree(buf);
            XSRETURN_EMPTY;
        }

        EXTEND(SP, count);
        for (i = 0; i < count; i++) {
            AV *av = newAV();
            av_extend(av, 1);
            av_push(av, newSViv(buf[i].col));
            av_push(av, newSViv(buf[i].row));
            PUSHs(sv_2mortal(newRV_noinc((SV *)av)));
        }

        if (buf != stack_buf)
            Safefree(buf);
        XSRETURN(count);


MODULE = Math::Geometry::HexGrid    PACKAGE = Math::Geometry::HexGrid::Hex

SV*
new(const char* class, int col, int row)
    PREINIT:
        AV *av;
        SV *rv;
    CODE:
        av = newAV();
        av_extend(av, 1);
        av_push(av, newSViv(col));
        av_push(av, newSViv(row));
        rv = newRV_noinc((SV *)av);
        RETVAL = sv_bless(rv, gv_stashpv(class, GV_ADD));
    OUTPUT:
        RETVAL

int
col(SV* self)
    PREINIT:
        HexOddr o;
    CODE:
        extract_hex_oddr(aTHX_ self, &o, 1, "col");
        RETVAL = o.col;
    OUTPUT:
        RETVAL

int
row(SV* self)
    PREINIT:
        HexOddr o;
    CODE:
        extract_hex_oddr(aTHX_ self, &o, 1, "row");
        RETVAL = o.row;
    OUTPUT:
        RETVAL

void
to_cube(SV* self)
    PREINIT:
        HexOddr o;
        HexCube c;
    PPCODE:
        extract_hex_oddr(aTHX_ self, &o, 1, "to_cube");
        c = hex_oddr_to_cube(o);
        EXTEND(SP, 3);
        PUSHs(sv_2mortal(newSViv(c.q)));
        PUSHs(sv_2mortal(newSViv(c.r)));
        PUSHs(sv_2mortal(newSViv(c.s)));
        XSRETURN(3);

int
distance_to(SV* self, SV* other)
    PREINIT:
        HexOddr a;
        HexOddr b;
    CODE:
        extract_hex_oddr(aTHX_ self, &a, 1, "distance_to");
        extract_hex_oddr(aTHX_ other, &b, 1, "distance_to");
        RETVAL = hex_distance(a, b);
    OUTPUT:
        RETVAL

bool
is_collinear_with(SV* self, SV* other)
    PREINIT:
        HexOddr a;
        HexOddr b;
    CODE:
        extract_hex_oddr(aTHX_ self, &a, 1, "is_collinear_with");
        extract_hex_oddr(aTHX_ other, &b, 1, "is_collinear_with");
        RETVAL = hex_is_collinear(a, b) ? TRUE : FALSE;
    OUTPUT:
        RETVAL

bool
equals(SV* self, SV* other, ...)
    PREINIT:
        HexOddr a;
        HexOddr b;
    CODE:
        if (!extract_hex_oddr(aTHX_ self, &a, 0, "equals") ||
            !extract_hex_oddr(aTHX_ other, &b, 0, "equals")) {
            RETVAL = FALSE;
        } else {
            RETVAL = (a.col == b.col && a.row == b.row) ? TRUE : FALSE;
        }
    OUTPUT:
        RETVAL

SV*
to_string(SV* self, ...)
    PREINIT:
        HexOddr o;
    CODE:
        extract_hex_oddr(aTHX_ self, &o, 1, "to_string");
        RETVAL = newSVpvf("%d,%d", o.col, o.row);
    OUTPUT:
        RETVAL
