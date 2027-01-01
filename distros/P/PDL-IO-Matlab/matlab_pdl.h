/* shared by the XS code and the C files */
#ifndef MATLAB_PDL_H
#define MATLAB_PDL_H

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "pdl.h"
#include "pdlcore.h"
#include <matio.h>

#ifndef PDL /* PDL::PP defines it in the XS code */
#define PDL PDL_IO_Matlab
#endif
extern Core *PDL;

/* extra_matio.c */
void extra_matio_print_all_var_info(mat_t *matfp, int printdata);

/* convert_matvar_pdl.c */
size_t matvar_nelem(const matvar_t *matvar);
int matvar_is_empty(const matvar_t *matvar);
char *matvar_to_pdl(matvar_t *matvar, int onedr, pdl **ndarray);
char *matvar_sparse_to_pdls(const matvar_t *matvar, pdl **which, pdl **vals);
char *read_next_matvar(mat_t *matfp, matvar_t **matvar);
char *read_matvar_path(mat_t *matfp, char **path, int npath, matvar_t **top,
                       matvar_t **matvar, int *bad);
char *matvar_to_chars(const matvar_t *matvar, uint32_t **chars, size_t *nchars);
size_t chars_to_utf8(const uint32_t *chars, size_t nchars, size_t first,
                     size_t step, char *out);
char *write_pdl_to_matlab_file(mat_t *mat, pdl *ndarray, char *varname, int onedw,
                               int compress, int *retval);

/* matvar_to_sv.c */
char *matvar_to_sv(pTHX_ matvar_t *matvar, int onedr, SV **sv);

#endif
