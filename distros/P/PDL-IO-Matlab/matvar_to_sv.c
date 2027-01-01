/* Convert matlab variables to Perl values. This is the part that needs Perl; it
   uses convert_matvar_pdl.c. As there, functions that can fail return NULL for
   success, else an error message, so that only XS code calls barf. */

#include "matlab_pdl.h"

/* Values inside a struct or cell that can't be represented become undef with
   a warning, so that they don't prevent reading the rest. */
static SV *matvar_inner_to_sv(pTHX_ matvar_t *matvar, int onedr, const char *label) {
  SV *sv;
  char *err = matvar_to_sv(aTHX_ matvar, onedr, &sv);
  if (!err) return sv;
  warn("PDL::IO::Matlab: using undef for %s: %s", label, err);
  return newSV(0);
}

/* one row: string; several rows: reference to an array of strings */
static char *matvar_char_to_sv(pTHX_ const matvar_t *matvar, SV **sv) {
  size_t nelem = matvar_nelem(matvar);
  if (nelem == 0 || !matvar->data) {
    *sv = newSVpvn("", 0);
    return NULL;
  }
  size_t nchars, rows = matvar->dims[0];
  uint32_t *chars;
  char *err = matvar_to_chars(matvar, &chars, &nchars);
  if (err) return err;
  char *buf = malloc(4 * (nelem / rows));
  if (!buf) {
    free(chars);
    return "matvar_char_to_sv: Out of memory.";
  }
  AV *av = rows > 1 ? newAV() : NULL;
  size_t i;
  for (i = 0; i < rows; i++) {
    *sv = newSVpvn(buf, chars_to_utf8(chars, nchars, i, rows, buf));
    sv_utf8_decode(*sv);
    if (av) av_push(av, *sv);
  }
  if (av) *sv = newRV_noinc((SV *)av);
  free(buf);
  free(chars);
  return NULL;
}

static SV *pdl_to_mortal_sv(pTHX_ pdl *p) {
  SV *sv = sv_newmortal();
  PDL->SetSV_PDL(sv, p);
  return sv;
}

/* The object is made in Perl, by _make_ccs in matlab.pd */
static char *matvar_sparse_to_sv(pTHX_ const matvar_t *matvar, SV **sv) {
  pdl *which, *vals;
  char *err = matvar_sparse_to_pdls(matvar, &which, &vals);
  if (err) return err;
  dSP;
  ENTER;
  SAVETMPS;
  PUSHMARK(SP);
  EXTEND(SP, 4);
  PUSHs(pdl_to_mortal_sv(aTHX_ which));
  PUSHs(pdl_to_mortal_sv(aTHX_ vals));
  PUSHs(sv_2mortal(newSVuv(matvar->dims[0])));
  PUSHs(sv_2mortal(newSVuv(matvar->dims[1])));
  PUTBACK;
  call_pv("PDL::IO::Matlab::_make_ccs", G_SCALAR);
  SPAGAIN;
  *sv = newSVsv(POPs);
  PUTBACK;
  FREETMPS;
  LEAVE;
  if (SvROK(*sv)) return NULL;
  sv_2mortal(*sv); /* not inside SvPV_nolen, a macro that can evaluate its argument twice */
  return SvPV_nolen(*sv); /* not an object: the reason */
}

static SV *matvar_element_to_sv(pTHX_ matvar_t *matvar, size_t index, int onedr) {
  matvar_t **data = matvar->data;
  if (matvar->class_type == MAT_C_CELL)
    return matvar_inner_to_sv(aTHX_ data[index], onedr, "cell element");
  HV *hv = newHV();
  unsigned i, nfields = Mat_VarGetNumberOfFields(matvar);
  char * const *names = Mat_VarGetStructFieldnames(matvar);
  for (i = 0; i < nfields; i++)
    (void)hv_store(hv, names[i], (I32)strlen(names[i]), matvar_inner_to_sv(aTHX_
      data ? data[index * nfields + i] : NULL, onedr, names[i]), 0);
  return newRV_noinc((SV *)hv);
}

/* nested arrays, so that element (i,j) in Matlab is ->[i-1][j-1] */
static SV *matvar_elements_to_sv(pTHX_ matvar_t *matvar, int axis, size_t offset,
                                 size_t stride, int onedr) {
  AV *av = newAV();
  size_t i;
  for (i = 0; i < matvar->dims[axis]; i++) {
    size_t index = offset + i * stride;
    av_push(av, axis == matvar->rank - 1 ? matvar_element_to_sv(aTHX_ matvar, index, onedr) :
      matvar_elements_to_sv(aTHX_ matvar, axis + 1, index, stride * matvar->dims[axis], onedr));
  }
  return newRV_noinc((SV *)av);
}

/* struct or cell */
static SV *matvar_container_to_sv(pTHX_ matvar_t *matvar, int onedr) {
  size_t nelem = matvar_nelem(matvar);
  if (matvar->class_type == MAT_C_STRUCT && nelem == 1)
    return matvar_element_to_sv(aTHX_ matvar, 0, onedr);
  if (nelem == 0 || (matvar->class_type == MAT_C_CELL && !matvar->data))
    return newRV_noinc((SV *)newAV());
  if (!onedr || matvar->rank != 2 || (matvar->dims[0] != 1 && matvar->dims[1] != 1))
    return matvar_elements_to_sv(aTHX_ matvar, 0, 0, 1, onedr);
  AV *av = newAV();
  size_t i;
  for (i = 0; i < nelem; i++)
    av_push(av, matvar_element_to_sv(aTHX_ matvar, i, onedr));
  return newRV_noinc((SV *)av);
}

char *matvar_to_sv(pTHX_ matvar_t *matvar, int onedr, SV **sv) {
  pdl *p;
  if (matvar_is_empty(matvar)) {
    PDL_Indx dims[2] = {0, 0};
    p = PDL->pdlnew();
    p->datatype = PDL_D;
    PDL->setdims(p, dims, 2);
  }
  else if (matvar->class_type == MAT_C_CHAR)
    return matvar_char_to_sv(aTHX_ matvar, sv);
  else if (matvar->class_type == MAT_C_SPARSE)
    return matvar_sparse_to_sv(aTHX_ matvar, sv);
  else if (matvar->class_type == MAT_C_STRUCT || matvar->class_type == MAT_C_CELL) {
    *sv = matvar_container_to_sv(aTHX_ matvar, onedr);
    return NULL;
  }
  else {
    char *err = matvar_to_pdl(matvar, onedr, &p);
    if (err) return err;
  }
  *sv = newSV(0);
  PDL->SetSV_PDL(*sv, p);
  return NULL;
}
