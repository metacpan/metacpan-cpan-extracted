%module "Math::GSL::Rstat"

%include "typemaps.i"
%include "gsl_typemaps.i"
%include "renames.i"

%{
    #include "gsl/gsl_rstat.h"
%}

#if MG_GSL_NUM_VERSION >= 2009
  %include "gsl/gsl_rstat.h"
#else
  %include "legacy/gsl-2.8/gsl_rstat.h"
#endif

%include "../pod/Rstat.pod"
