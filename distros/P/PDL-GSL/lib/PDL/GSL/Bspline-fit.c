#include <stdio.h>
#include <gsl/gsl_bspline.h>
#include <gsl/gsl_multifit.h>
#include <gsl/gsl_statistics.h>
#include <gsl/gsl_errno.h>
#include "gslerr.h"

#define ERROR_TIDY(x) \
  do { status = x; if (status != GSL_SUCCESS) goto tidyup; } while (0)

int bspline_linear_fit( double *xin, double *yin, int n, int ncoeffs, int k,
                         double *xout, double *yout, double *yout_deriv,
                         double *yout_err, double *yout_deriv_err, int nout) {

  int status = GSL_SUCCESS;
  size_t nbreak = ncoeffs + 2 - k;
  int nderiv = 1; // number of derivatives to compute
  size_t i, j;
  gsl_matrix *dB = NULL;
  gsl_matrix *dB_nz = NULL;
  gsl_bspline_workspace *bw = gsl_bspline_alloc(k, nbreak);
  gsl_vector *B = gsl_vector_alloc(ncoeffs);
  gsl_matrix *X = gsl_matrix_alloc(n, ncoeffs);
  gsl_vector *c = gsl_vector_alloc(ncoeffs);
  gsl_matrix *cov = gsl_matrix_alloc(ncoeffs, ncoeffs);
  if (!bw || !B || !X || !c || !cov) { status = GSL_ENOMEM; goto tidyup; }
  gsl_multifit_linear_workspace *mw = gsl_multifit_linear_alloc(n, ncoeffs);
  if (!mw) { status = GSL_EINVAL; goto tidyup; }
  if (yout_deriv != NULL) {
    dB = gsl_matrix_alloc(ncoeffs, nderiv + 1);
    dB_nz = gsl_matrix_alloc(k, nderiv + 1);
    if (!dB || !dB_nz) { status = GSL_ENOMEM; goto tidyup; }
  }

  ERROR_TIDY(gsl_bspline_init_uniform(xin[0], xin[n-1], bw));

  /* construct the fit matrix X */
  for (i = 0; i < n; ++i) {
    ERROR_TIDY(gsl_bspline_eval(xin[i], B, bw));
    gsl_matrix_set_row(X, i, B);
  }
  double chisq;
  gsl_vector_const_view yv = gsl_vector_const_view_array(yin, n);
  ERROR_TIDY(gsl_multifit_linear(X, &yv.vector, c, cov, &chisq, mw));

  {
    double yi, yerr;

    if ( yout_deriv != NULL ) {
      size_t istart;
      for (i = 0; i < nout; i++) {
        gsl_matrix_set_zero(dB);
        ERROR_TIDY(gsl_bspline_basis_deriv(xout[i], nderiv, dB_nz, &istart, bw));
        gsl_matrix_view dB_sub = gsl_matrix_submatrix(dB, istart, 0, k, nderiv + 1);
        gsl_matrix_memcpy(&dB_sub.matrix, dB_nz);

        if ( yout != NULL ) {
          gsl_vector_const_view v0 = gsl_matrix_const_column(dB, 0);
          ERROR_TIDY(gsl_multifit_linear_est(&v0.vector, c, cov, &yi, &yerr));
          yout[i] = yi;
          if (yout_err != NULL) yout_err[i] = yerr;
        }

        gsl_vector_const_view v1 = gsl_matrix_const_column(dB, 1);
        ERROR_TIDY(gsl_multifit_linear_est(&v1.vector, c, cov, &yi, &yerr));
        yout_deriv[i] = yi;
        if (yout_deriv_err != NULL) yout_deriv_err[i] = yerr;
      }
    } else if ( yout != NULL ) {
      for (i = 0; i < nout; i++) {
        ERROR_TIDY(gsl_bspline_eval(xout[i], B, bw));
        ERROR_TIDY(gsl_multifit_linear_est(B, c, cov, &yi, &yerr));
        yout[i] = yi;
        if (yout_err != NULL) yout_err[i] = yerr;
      }
    }
  }

tidyup:
  gsl_bspline_free(bw);
  gsl_matrix_free(dB);
  gsl_matrix_free(dB_nz);
  gsl_vector_free(B);
  gsl_matrix_free(X);
  gsl_vector_free(c);
  gsl_matrix_free(cov);
  gsl_multifit_linear_free(mw);
  return status;
}
