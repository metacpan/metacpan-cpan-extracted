#include <gsl/gsl_errno.h>

extern char pdl_gsl_errstr[100];
extern int pdl_gsl_errno;
extern void pdl_gsl_handler(const char * reason,
  const char * file, int line,
  int gsl_errno
);

#define GSLERR(x,y) \
  { \
    pdl_gsl_errno = GSL_SUCCESS; \
    char *reason = "", *comma = ""; \
    int status = x y; \
    if (status == GSL_SUCCESS && pdl_gsl_errno != GSL_SUCCESS) { \
      status = pdl_gsl_errno; \
      comma = ", "; \
      reason = pdl_gsl_errstr; \
    } \
    if (status != GSL_SUCCESS) \
      return PDL->make_error(PDL_EUSERERROR, "Error in %s: %s%s%s", #x, gsl_strerror(status), comma, reason); \
  }

#define GSLERR2(out,x,y) \
  { \
    pdl_gsl_errno = GSL_SUCCESS; \
    out = x y; \
    char *comma = ", "; \
    char *reason = pdl_gsl_errstr; \
    if (pdl_gsl_errno != GSL_SUCCESS) \
      return PDL->make_error(PDL_EUSERERROR, "Error in %s: %s%s%s", #x, gsl_strerror(pdl_gsl_errno), comma, reason); \
  }

#define GSLERR3_start \
  { \
    pdl_gsl_errno = GSL_SUCCESS;

#define GSLERR3_end(x) \
    char *comma = ", "; \
    char *reason = pdl_gsl_errstr; \
    if (pdl_gsl_errno != GSL_SUCCESS) \
      return PDL->make_error(PDL_EUSERERROR, "Error in %s: %s%s%s", #x, gsl_strerror(pdl_gsl_errno), comma, reason); \
  }
