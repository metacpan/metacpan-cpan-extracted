/* abi.h - the table that vidfrm_abi.h describes: for the binding to hand
 * to another extension, and for the engine's own tests to call.
 *
 * vidfrm_abi.h is what a stranger is given, and it knows nothing of the
 * engine. What joins the two is src/abi.c, which will not compile if a
 * number in that header is no longer the engine's. */
#ifndef VIDFRM_ABI_TABLE_H
#define VIDFRM_ABI_TABLE_H

#include "vidfrm_abi.h"

/* The one table. Never NULL, the same address at every call, and never
 * written to. */
const vidfrm_abi *vidfrm_abi_table(void);

#endif
