/* Integration shim: preserve the upstream files but never exit the Perl host. */
#ifndef MATH_RMATH_KERNEL_BRIDGE_H
#define MATH_RMATH_KERNEL_BRIDGE_H
#include <stdlib.h>
extern void math_rmath_kernel_abort(int status);
#define exit(status) math_rmath_kernel_abort(status)
#endif
