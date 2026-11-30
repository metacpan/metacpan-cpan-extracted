/* abi.h - the table that piclock_abi.h describes: for the binding to hand
 * to another extension, and for the engine's own tests to call.
 *
 * piclock_abi.h is what a stranger is given, and it knows nothing of the
 * engine. What joins the two is src/abi.c, which will not compile if a
 * number in that header is no longer the engine's. */
#ifndef PICLOCK_ABI_TABLE_H
#define PICLOCK_ABI_TABLE_H

#include "piclock_abi.h"

/* The one table. Never NULL, the same address at every call, and never
 * written to. */
const piclock_abi *piclock_abi_table(void);

#endif
