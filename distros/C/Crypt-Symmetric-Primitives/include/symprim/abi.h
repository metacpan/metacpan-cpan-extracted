/* abi.h - the table that symprim_abi.h describes: for the binding to hand
 * to another extension, and for the engine's own tests to call.
 *
 * symprim_abi.h is what a stranger is given, and it knows nothing of the
 * engine. What joins the two is src/abi.c, which will not compile if a
 * number in that header is no longer the engine's. */
#ifndef SYMPRIM_ABI_TABLE_H
#define SYMPRIM_ABI_TABLE_H

#include "symprim_abi.h"

/* The one table. Never NULL, the same address at every call, and never
 * written to. */
const symprim_abi *symprim_abi_table(void);

#endif
