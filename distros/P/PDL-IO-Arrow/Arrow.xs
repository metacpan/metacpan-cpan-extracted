#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "pdl.h"
#include "pdlcore.h"
#include "arrow_bridge.h"

static Core* PDL;

static const char* pdl_name_from_datatype(int dt) {
    switch (dt) {
        case PDL_D:   return "double";
        case PDL_F:   return "float";
        case PDL_SB:  return "sbyte";
        case PDL_B:   return "byte";
        case PDL_S:   return "short";
        case PDL_US:  return "ushort";
        case PDL_L:   return "long";
        case PDL_UL:  return "ulong";
        case PDL_LL:  return "longlong";
        case PDL_ULL: return "ulonglong";
        case PDL_CF:  return "cfloat";
        case PDL_CD:  return "cdouble";
        default:      return NULL;
    }
}

static HV* table_to_hv(pTHX_ PdlArrowTable* tbl, HV* type_map, HV* masks_out) {
    HV* out = newHV();
    for (size_t i = 0; i < tbl->num_columns; ++i) {
        const char* cname = tbl->columns[i].name;
        const char* tname = tbl->columns[i].type_name;

        if (strcmp(tname, "utf8") == 0) {
            AV* av = newAV();
            int64_t n = tbl->columns[i].num_elements;
            if (n > 0) av_extend(av, (SSize_t)(n - 1));
            for (int64_t j = 0; j < n; ++j) {
                if (tbl->columns[i].strings && tbl->columns[i].strings[j]) {
                    SV* s = newSVpvn(tbl->columns[i].strings[j],
                                     (STRLEN)tbl->columns[i].string_lens[j]);
                    SvUTF8_on(s);
                    av_push(av, s);
                } else {
                    av_push(av, newSV(0)); /* undef */
                }
            }
            hv_store(out, cname, (I32)strlen(cname), newRV_noinc((SV*)av), 0);
            continue;
        }

        SV** dt_sv = hv_fetch(type_map, tname, (I32)strlen(tname), 0);
        if (!dt_sv || !SvOK(*dt_sv)) {
            SvREFCNT_dec((SV*)out);
            pdl_arrow_table_free(tbl);
            croak("Unsupported PDL datatype: %s", tname);
        }
        pdl* p = PDL->pdlnew();
        p->datatype = (int)SvIV(*dt_sv);
        PDL_Indx dims[1];
        dims[0] = (PDL_Indx)tbl->columns[i].num_elements;
        PDL->setdims(p, dims, 1);
        PDL->allocdata(p);
        if (tbl->columns[i].data_len > 0 && p->data) {
            memcpy(p->data, tbl->columns[i].data, tbl->columns[i].data_len);
        }
        SV* sv = sv_newmortal();
        PDL->SetSV_PDL(sv, p);
        SvREFCNT_inc(sv);
        hv_store(out, cname, (I32)strlen(cname), sv, 0);

        if (masks_out && tbl->columns[i].valid_bitmap && tbl->columns[i].num_elements > 0) {
            pdl* mp = PDL->pdlnew();
            mp->datatype = PDL_B;
            PDL->setdims(mp, dims, 1);
            PDL->allocdata(mp);
            if (mp->data) {
                memcpy(mp->data, tbl->columns[i].valid_bitmap, (size_t)tbl->columns[i].num_elements);
            }
            SV* msv = sv_newmortal();
            PDL->SetSV_PDL(msv, mp);
            SvREFCNT_inc(msv);
            hv_store(masks_out, cname, (I32)strlen(cname), msv, 0);
        }
    }
    return out;
}

static const char** unpack_proj_cols(pTHX_ SV* proj_sv, size_t* out_n) {
    *out_n = 0;
    if (!proj_sv || !SvOK(proj_sv) || !SvROK(proj_sv) || SvTYPE(SvRV(proj_sv)) != SVt_PVAV) {
        return NULL;
    }
    AV* av = (AV*)SvRV(proj_sv);
    SSize_t n = av_len(av) + 1;
    if (n <= 0) return NULL;
    const char** arr = NULL;
    Newxz(arr, (size_t)n, const char*);
    for (SSize_t i = 0; i < n; ++i) {
        SV** elem = av_fetch(av, i, 0);
        arr[i] = (elem && SvOK(*elem)) ? SvPV_nolen(*elem) : "";
    }
    *out_n = (size_t)n;
    return arr;
}

MODULE = PDL::IO::Arrow    PACKAGE = PDL::IO::Arrow

PROTOTYPES: DISABLE

BOOT:
{
    SV* CoreSV = get_sv("PDL::SHARE", FALSE);
    if (CoreSV == NULL) {
        Perl_croak(aTHX_ "PDL::IO::Arrow requires PDL::Core to be loaded first");
    }
    PDL = INT2PTR(Core*, SvIV(CoreSV));
}

HV*
_xs_read_pdls(const char* path, int format, HV* type_map, SV* proj_sv, HV* masks_out)
CODE:
    size_t n_proj = 0;
    const char** proj = unpack_proj_cols(aTHX_ proj_sv, &n_proj);
    PdlArrowTable* tbl = pdl_arrow_read_file_ex(path, format, proj, n_proj);
    if (proj) Safefree(proj);
    if (!tbl) {
        croak("Out of memory in pdl_arrow_read_file_ex");
    }
    if (tbl->error) {
        SV* err = sv_2mortal(newSVpv(tbl->error, 0));
        pdl_arrow_table_free(tbl);
        croak("%s", SvPV_nolen(err));
    }
    HV* out = table_to_hv(aTHX_ tbl, type_map, masks_out);
    pdl_arrow_table_free(tbl);
    RETVAL = out;
OUTPUT:
    RETVAL

void
_xs_write_pdls(const char* path, int format, AV* names_av, AV* vals_av, AV* masks_av)
CODE:
    SSize_t n = av_len(names_av) + 1;
    if (n <= 0 || av_len(vals_av) + 1 != n) {
        croak("Column names and values arrays must be non-empty and equal length");
    }
    PdlArrowColumn* cols = NULL;
    Newxz(cols, (size_t)n, PdlArrowColumn);

    for (SSize_t i = 0; i < n; ++i) {
        SV** sv_name = av_fetch(names_av, i, 0);
        SV** sv_val  = av_fetch(vals_av,  i, 0);
        if (!sv_name || !sv_val) {
            for (SSize_t k = 0; k < i; ++k) {
                if (cols[k].strings) Safefree(cols[k].strings);
                if (cols[k].string_lens) Safefree(cols[k].string_lens);
            }
            Safefree(cols);
            croak("Missing column name or value at index %ld", (long)i);
        }
        cols[i].name = (char*)SvPV_nolen(*sv_name);

        if (SvROK(*sv_val) && SvTYPE(SvRV(*sv_val)) == SVt_PVAV) {
            AV* sav = (AV*)SvRV(*sv_val);
            SSize_t sn = av_len(sav) + 1;
            char**  strs = NULL;
            size_t* lens = NULL;
            if (sn > 0) {
                Newxz(strs, (size_t)sn, char*);
                Newxz(lens, (size_t)sn, size_t);
                for (SSize_t j = 0; j < sn; ++j) {
                    SV** elem = av_fetch(sav, j, 0);
                    if (elem && SvOK(*elem)) {
                        STRLEN len = 0;
                        char* pv = SvPVutf8(*elem, len);
                        strs[j] = pv;
                        lens[j] = (size_t)len;
                    }
                }
            }
            cols[i].type_name    = (char*)"utf8";
            cols[i].strings      = strs;
            cols[i].string_lens  = lens;
            cols[i].num_elements = (int64_t)sn;
            continue;
        }

        pdl* p = PDL->SvPDLV(*sv_val);
        PDL->make_physical(p);
        const char* tname = pdl_name_from_datatype(p->datatype);
        if (!tname) {
            for (SSize_t k = 0; k < i; ++k) {
                if (cols[k].strings) Safefree(cols[k].strings);
                if (cols[k].string_lens) Safefree(cols[k].string_lens);
            }
            Safefree(cols);
            croak("Unsupported PDL datatype id %d for column %s", p->datatype, SvPV_nolen(*sv_name));
        }
        cols[i].type_name    = (char*)tname;
        cols[i].data         = (uint8_t*)p->data;
        cols[i].num_elements = (int64_t)p->nvals;
        cols[i].data_len     = (size_t)(p->nvals * PDL->howbig(p->datatype));

        SV** sv_mask = av_fetch(masks_av, i, 0);
        if (sv_mask && SvOK(*sv_mask)) {
            pdl* mp = PDL->SvPDLV(*sv_mask);
            PDL->make_physical(mp);
            if (mp->datatype == PDL_B && mp->nvals == p->nvals) {
                cols[i].valid_bitmap = (uint8_t*)mp->data;
            }
        }
    }

    char* err = pdl_arrow_write_file(path, format, cols, (size_t)n);
    for (SSize_t k = 0; k < n; ++k) {
        if (cols[k].strings) Safefree(cols[k].strings);
        if (cols[k].string_lens) Safefree(cols[k].string_lens);
    }
    Safefree(cols);
    if (err) {
        SV* err_sv = sv_2mortal(newSVpv(err, 0));
        pdl_arrow_string_free(err);
        croak("%s", SvPV_nolen(err_sv));
    }

IV
_xs_stream_open(const char* path, int format, SV* proj_sv, IV batch_size)
CODE:
    size_t n_proj = 0;
    const char** proj = unpack_proj_cols(aTHX_ proj_sv, &n_proj);
    char* err = NULL;
    PdlArrowStream* st = pdl_arrow_stream_open(path, format, proj, n_proj, (int64_t)batch_size, &err);
    if (proj) Safefree(proj);
    if (!st) {
        SV* err_sv = sv_2mortal(newSVpv(err ? err : "Failed to open Arrow stream", 0));
        if (err) pdl_arrow_string_free(err);
        croak("%s", SvPV_nolen(err_sv));
    }
    RETVAL = PTR2IV(st);
OUTPUT:
    RETVAL

SV*
_xs_stream_next(IV ptr, HV* type_map, HV* masks_out)
CODE:
    char* err = NULL;
    PdlArrowTable* tbl = pdl_arrow_stream_next(INT2PTR(PdlArrowStream*, ptr), &err);
    if (err) {
        SV* err_sv = sv_2mortal(newSVpv(err, 0));
        pdl_arrow_string_free(err);
        if (tbl) pdl_arrow_table_free(tbl);
        croak("%s", SvPV_nolen(err_sv));
    }
    if (!tbl) {
        RETVAL = &PL_sv_undef;
    } else if (tbl->error) {
        SV* err_sv = sv_2mortal(newSVpv(tbl->error, 0));
        pdl_arrow_table_free(tbl);
        croak("%s", SvPV_nolen(err_sv));
    } else {
        HV* out = table_to_hv(aTHX_ tbl, type_map, masks_out);
        pdl_arrow_table_free(tbl);
        RETVAL = newRV_noinc((SV*)out);
    }
OUTPUT:
    RETVAL

IV
_xs_stream_export_c_stream(IV ptr)
CODE:
    char* err = NULL;
    void* cs = pdl_arrow_stream_export_c_stream(INT2PTR(PdlArrowStream*, ptr), &err);
    if (!cs) {
        SV* err_sv = sv_2mortal(newSVpv(err ? err : "Failed to export ArrowArrayStream", 0));
        if (err) pdl_arrow_string_free(err);
        croak("%s", SvPV_nolen(err_sv));
    }
    RETVAL = PTR2IV(cs);
OUTPUT:
    RETVAL

void
_xs_c_stream_free(IV c_ptr)
CODE:
    pdl_arrow_c_stream_free(INT2PTR(void*, c_ptr));

void
_xs_stream_close(IV ptr)
CODE:
    pdl_arrow_stream_close(INT2PTR(PdlArrowStream*, ptr));

HV*
_xs_read_ipc_stream_buffer(SV* bytes_sv, HV* type_map, HV* masks_out)
CODE:
    STRLEN len = 0;
    const char* ptr = SvPVbyte(bytes_sv, len);
    PdlArrowTable* tbl = pdl_arrow_read_ipc_stream_buffer((const uint8_t*)ptr, (size_t)len);
    if (!tbl) croak("Out of memory reading Arrow IPC stream buffer");
    if (tbl->error) {
        SV* err_sv = sv_2mortal(newSVpv(tbl->error, 0));
        pdl_arrow_table_free(tbl);
        croak("%s", SvPV_nolen(err_sv));
    }
    HV* out = table_to_hv(aTHX_ tbl, type_map, masks_out);
    pdl_arrow_table_free(tbl);
    RETVAL = out;
OUTPUT:
    RETVAL

SV*
_xs_write_ipc_stream_buffer(AV* col_specs)
CODE:
    SSize_t n = av_len(col_specs) + 1;
    if (n <= 0) croak("At least one column is required");
    PdlArrowColumn* cols;
    Newxz(cols, n, PdlArrowColumn);
    for (SSize_t i = 0; i < n; ++i) {
        SV** elem = av_fetch(col_specs, i, 0);
        if (!elem || !SvROK(*elem) || SvTYPE(SvRV(*elem)) != SVt_PVHV) {
            Safefree(cols);
            croak("Each column spec must be a hashref");
        }
        HV* chv = (HV*)SvRV(*elem);
        SV** name_sv = hv_fetchs(chv, "name", 0);
        SV** type_sv = hv_fetchs(chv, "type", 0);
        SV** num_sv  = hv_fetchs(chv, "num_elements", 0);
        SV** data_sv = hv_fetchs(chv, "data", 0);
        SV** mask_sv = hv_fetchs(chv, "valid_bitmap", 0);
        SV** strs_sv = hv_fetchs(chv, "strings", 0);
        if (!name_sv || !type_sv || !num_sv) {
            Safefree(cols);
            croak("Column spec missing required fields");
        }
        cols[i].name         = SvPV_nolen(*name_sv);
        cols[i].type_name    = SvPV_nolen(*type_sv);
        cols[i].num_elements = (int64_t)SvIV(*num_sv);
        if (strs_sv && SvROK(*strs_sv) && SvTYPE(SvRV(*strs_sv)) == SVt_PVAV) {
            AV* sav = (AV*)SvRV(*strs_sv);
            int64_t cnt = cols[i].num_elements;
            Newxz(cols[i].strings, cnt > 0 ? cnt : 1, char*);
            Newxz(cols[i].string_lens, cnt > 0 ? cnt : 1, size_t);
            for (int64_t k = 0; k < cnt; ++k) {
                SV** s_el = av_fetch(sav, k, 0);
                if (s_el && SvOK(*s_el)) {
                    STRLEN slen = 0;
                    char* sp = SvPVutf8(*s_el, slen);
                    cols[i].strings[k]     = sp;
                    cols[i].string_lens[k] = (size_t)slen;
                }
            }
        } else if (data_sv && SvOK(*data_sv)) {
            STRLEN dlen = 0;
            cols[i].data     = (uint8_t*)SvPVbyte(*data_sv, dlen);
            cols[i].data_len = (size_t)dlen;
            if (mask_sv && SvOK(*mask_sv)) {
                STRLEN mlen = 0;
                cols[i].valid_bitmap = (uint8_t*)SvPVbyte(*mask_sv, mlen);
            }
        }
    }
    uint8_t* out_buf = NULL;
    size_t   out_len = 0;
    char* err = pdl_arrow_write_ipc_stream_buffer(cols, (size_t)n, &out_buf, &out_len);
    for (SSize_t i = 0; i < n; ++i) {
        if (cols[i].strings)     Safefree(cols[i].strings);
        if (cols[i].string_lens) Safefree(cols[i].string_lens);
    }
    Safefree(cols);
    if (err) {
        SV* err_sv = sv_2mortal(newSVpv(err, 0));
        pdl_arrow_string_free(err);
        if (out_buf) pdl_arrow_buffer_free(out_buf);
        croak("%s", SvPV_nolen(err_sv));
    }
    RETVAL = newSVpvn((const char*)out_buf, (STRLEN)out_len);
    pdl_arrow_buffer_free(out_buf);
OUTPUT:
    RETVAL
