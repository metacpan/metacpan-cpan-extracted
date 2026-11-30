/* abi.h - the table that imgpix_abi.h describes: for the binding to hand
 * to another extension, and for the engine's own tests to call.
 *
 * imgpix_abi.h is what a stranger is given, and it knows nothing of the
 * engine. What joins the two is src/abi.c, which will not compile if a
 * number in that header is no longer the engine's. */
#ifndef IMGPIX_ABI_TABLE_H
#define IMGPIX_ABI_TABLE_H

#include "imgpix_abi.h"

/* The one table. Never NULL, the same address at every call, and never
 * written to. */
const imgpix_abi *imgpix_abi_table(void);

#endif
