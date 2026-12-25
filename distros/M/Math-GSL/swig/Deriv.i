%module "Math::GSL::Deriv"
// Danger Will Robinson, for realz!

%include "typemaps.i"
%include "gsl_typemaps.i"
%include "renames.i"

%{
    #include "gsl/gsl_math.h"
    #include "gsl/gsl_deriv.h"
%}

%include "gsl/gsl_math.h"
// The adaptive interface added in GSL 2.9 needs typemaps before it can be wrapped
%include "legacy/gsl-2.8/gsl_deriv.h"
%include "../pod/Deriv.pod"
