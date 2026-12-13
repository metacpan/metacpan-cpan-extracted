MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::CLI::Raster

SV *
new(const char *class, ...)
  PREINIT:
    IV columns = 0, rows = 0;
    int depth = 24, ascii = 0, fine = 0, i;
  CODE:
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i)), text = pl_word(aTHX_ ST(i + 1));
        uint64_t n;
        IV size = rt_word_count(text, 4, &n) ? (IV)n : 0;
        if (rt_word_is(name, "depth")) depth = (int)SvIV(ST(i + 1));
        else if (rt_word_is(name, "ascii")) ascii = SvTRUE(ST(i + 1)) ? 1 : 0;
        else if (rt_word_is(name, "fine")) fine = SvTRUE(ST(i + 1)) ? 1 : 0;
        else if (rt_word_is(name, "columns")) columns = size;
        else if (rt_word_is(name, "rows")) rows = size;
    }
    if (columns < 1 || columns > TERM_MOST) croak("columns is not a number from 1 to %d", TERM_MOST);
    if (rows < 1 || rows > TERM_MOST) croak("rows is not a number from 1 to %d", TERM_MOST);
    RETVAL = pl_wrap(aTHX_ class, term_new((int)columns, (int)rows, depth, ascii, fine));
  OUTPUT:
    RETVAL

int
columns(term_raster *t)
  ALIAS:
    rows = 1
    width = 2
    height = 3
  CODE:
    RETVAL = ix == 0 ? t->columns : ix == 1 ? t->rows : ix == 2 ? t->wide : t->high;
  OUTPUT:
    RETVAL

void
keep(term_raster *t)
  ALIAS:
    back = 1
  CODE:
    if (ix == 0) term_keep(t);
    else term_back(t);

void
clip(term_raster *t, int x = 0, int y = 0, int w = t->wide, int h = t->high)
  CODE:
    term_clip(t, x, y, w, h);

void
rect(term_raster *t, float x, float y, float w, float h, U32 rgb, float a = 1, U32 to = rgb, float a1 = a)
  PREINIT:
    float p[8];
    term_ink k;
  CODE:
    p[0] = p[6] = x; p[2] = p[4] = x + w;
    p[1] = p[3] = y; p[5] = p[7] = y + h;
    k = term_ink_of(rgb, a, to, a1, x, y, x, y + h);
    term_poly(t, p, 4, &k);

void
poly(term_raster *t, AV *points, U32 rgb, float a = 1, U32 to = rgb, float a1 = a, float x0 = 0, float y0 = 0, float x1 = 0, float y1 = 0)
  PREINIT:
    float p[2 * TERM_POINTS];
    int i, n;
    term_ink k;
  CODE:
    n = (int)(av_len(points) + 1) / 2;
    if (n < 3 || n > TERM_POINTS) croak("a polygon has from 3 to %d corners, not %d", TERM_POINTS, n);
    for (i = 0; i < 2 * n; i++) {
        SV **sv = av_fetch(points, i, 0);
        p[i] = sv ? (float)SvNV(*sv) : 0;
    }
    k = term_ink_of(rgb, a, to, a1, x0, y0, x1, y1);
    term_poly(t, p, n, &k);

void
line(term_raster *t, float x0, float y0, float x1, float y1, float wide, U32 rgb, float a = 1, U32 to = rgb, float a1 = a)
  PREINIT:
    term_ink k;
  CODE:
    k = term_ink_of(rgb, a, to, a1, x0, y0, x1, y1);
    term_line(t, x0, y0, x1, y1, wide, &k);

void
glow(term_raster *t, float x, float y, float rx, float ry, U32 rgb, float strength)
  CODE:
    term_glow(t, x, y, rx, ry, rgb, strength);

void
jet(term_raster *t, float x0, float y0, float x1, float y1, float w0, float w1, U32 rgb, U32 to, float strength)
  CODE:
    term_jet(t, x0, y0, x1, y1, w0, w1, rgb, to, strength);

void
dot(term_raster *t, float x, float y, U32 rgb, float a = 1)
  CODE:
    term_dot(t, x, y, rgb, a);

NV
dots(term_raster *t, float x0, float y0, float x1, float y1, U32 rgb, float a = 1, float on = 1, float off = 0, float at = 0)
  CODE:
    RETVAL = term_dots(t, x0, y0, x1, y1, rgb, a, on, off, at);
  OUTPUT:
    RETVAL

void
text(term_raster *t, int column, int row, SV *text, U32 ink, IV ground = -1, int bold = 0)
  PREINIT:
    STRLEN n;
    const U8 *s, *e;
  CODE:
    s = (const U8 *)SvPVutf8(text, n);
    e = s + n;
    while (s < e) {
        STRLEN one;
        uint32_t c = (uint32_t)utf8_to_uvchr_buf(s, e, &one);
        if (t->ascii && c > 126) c = '?';
        term_put(t, column++, row, c, ink, ground < 0 ? TERM_UNSET : (uint32_t)ground, bold);
        s += one;
    }

SV *
changes(term_raster *t)
  CODE:
    term_changes(t);
    RETVAL = newSVpvn(t->out, t->used);
    SvUTF8_on(RETVAL);
  OUTPUT:
    RETVAL

SV *
lines(term_raster *t)
  PREINIT:
    int row, column;
    term_cell cell;
  CODE:
    t->used = 0;
    for (row = 0; row < t->rows; row++) {
        for (column = 0; column < t->columns; column++) {
            term_show(t, column, row, &cell);
            term_utf8(t, cell.glyph);
        }
        term_text(t, "\n");
    }
    RETVAL = newSVpvn(t->out, t->used);
    SvUTF8_on(RETVAL);
  OUTPUT:
    RETVAL

void
cell(term_raster *t, int column, int row)
  PREINIT:
    term_cell cell;
  PPCODE:
    if (column < 0 || row < 0 || column >= t->columns || row >= t->rows) XSRETURN_EMPTY;
    term_show(t, column, row, &cell);
    EXTEND(SP, 4);
    mPUSHu(cell.glyph);
    mPUSHu(cell.ink);
    mPUSHu(cell.ground);
    mPUSHi(cell.bold);

SV *
sample(term_raster *t, int x, int y)
  CODE:
    RETVAL = x < 0 || y < 0 || x >= t->wide || y >= t->high ? newSV(0)
           : newSVuv(term_rgb(t->px[(size_t)y * t->wide + x].r, t->px[(size_t)y * t->wide + x].g, t->px[(size_t)y * t->wide + x].b));
  OUTPUT:
    RETVAL

void
DESTROY(term_raster *t)
  CODE:
    term_free(t);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
