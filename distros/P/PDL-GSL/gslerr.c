#include <stdio.h>

char pdl_gsl_errstr[100];
int pdl_gsl_errno;
void pdl_gsl_handler(const char * reason,
  const char * file, int line,
  int gsl_errno
) {
  snprintf(pdl_gsl_errstr, sizeof(pdl_gsl_errstr), "%s:%d: %s", file, line, reason);
  pdl_gsl_errno = gsl_errno;
}
