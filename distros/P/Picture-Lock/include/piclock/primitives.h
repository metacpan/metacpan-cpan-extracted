/* primitives.h - the hash, the password hash, the seal, the system's random
 * bytes, the wipe and the compare are not this engine's own. They are those
 * of Crypt::Symmetric::Primitives, and every one of them is called through
 * the table that module hands over when Picture::Lock loads.
 *
 * symprim_abi.h, which that module installs, says what the table holds.
 * blake2b.h, argon2id.h, xchacha20poly1305.h and wipe.h give the engine its
 * own names for the members it calls, so that no call in it had to change. */
#ifndef PICLOCK_PRIMITIVES_H
#define PICLOCK_PRIMITIVES_H

#include "symprim_abi.h"

/* The table. NULL until piclock_set_primitives has been given one, and a
 * call through it before then follows a NULL: the binding sets it as it
 * loads, before any function of the engine can be reached, and a program
 * with no perl in it sets it first of all. One a process and not guarded:
 * set it before any other thread runs. */
extern const symprim_abi *piclock_primitives;

/* PICLOCK_OK, or PICLOCK_E_ARGUMENT for a NULL, for a table of a version
 * below the one this engine was compiled against, and for one too short to
 * hold every member it calls. A table that is refused is not kept, and the
 * one before it stands. */
int piclock_set_primitives(const symprim_abi *table);

#endif
