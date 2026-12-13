#define PERL_NO_GET_CONTEXT
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#define RT_ALLOC(n, size)   safecalloc(n, size)
#define RT_AGAIN(p, size)   saferealloc(p, size)
#define RT_FREE(p)          Safefree(p)
#include "rt/rt_session.h"
#include "view/rv_view.h"
#include "perl/pl_glue.h"

#define TERM_ALLOC(n, size) safecalloc(n, size)
#define TERM_FREE(p)        Safefree(p)
#include "term/term_encode.h"

MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown

PROTOTYPES: DISABLE

INCLUDE: xs/engine.xs

INCLUDE: xs/fixed.xs

INCLUDE: xs/vehicle.xs

INCLUDE: xs/solver.xs

INCLUDE: xs/flight.xs

INCLUDE: xs/record.xs

INCLUDE: xs/session.xs

INCLUDE: xs/view.xs

INCLUDE: xs/raster.xs
