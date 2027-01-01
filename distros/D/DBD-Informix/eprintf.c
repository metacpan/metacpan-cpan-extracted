/*
 * vim: set ts=4 sw=4 et:
 *
 * File:        eprintf.c
 * Description: GCC assert() macro support function __eprintf()
 *
 * Copyright 1998      Jonathan Leffler
 * Copyright 2026      HCL Technologies Ltd.  All rights reserved.
 *
 * You may distribute under the terms of either the GNU General Public
 * License or the Artistic License, as specified in the Perl README file.
 */

#undef NULL /* Avoid errors if stdio.h and our stddef.h mismatch */

#include <stdio.h>

/* This is used by the `assert' macro.  */
void __eprintf(const char *string,
               const char *expression,
               int line,
               const char *filename)
{
    fprintf(stderr, string, expression, line, filename);
    fflush(stderr);
    abort();
}
