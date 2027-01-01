/*
 * vim: set ts=4 sw=4 et:
 *
 * File:        posixver.h
 * Description: Request appropriate POSIX and X/Open Support
 *
 * Copyright 2010-2025 Jonathan Leffler
 * Copyright 2026      HCL Technologies Ltd.  All rights reserved.
 *
 * You may distribute under the terms of either the GNU General Public
 * License or the Artistic License, as specified in the Perl README file.
 */

#ifndef DBD_IX_POSIXVER_H
#define DBD_IX_POSIXVER_H

/*
** Include this file before including system headers.  By default, with
** C17 support from the compiler, it requests POSIX 2024 support.  With
** C99 support from the compiler, it requests POSIX 2008 support.  With
** C89 support only, it requests POSIX 1997 support.  Override the
** default behaviour by setting either _XOPEN_SOURCE or _POSIX_C_SOURCE.
*/

/* _XOPEN_SOURCE 800 is loosely equivalent to _POSIX_C_SOURCE 202405L */
/* _XOPEN_SOURCE 700 is loosely equivalent to _POSIX_C_SOURCE 200809L */
/* _XOPEN_SOURCE 600 is loosely equivalent to _POSIX_C_SOURCE 200112L */
/* _XOPEN_SOURCE 500 is loosely equivalent to _POSIX_C_SOURCE 199506L */

#if !defined(_XOPEN_SOURCE) && !defined(_POSIX_C_SOURCE)
#if defined(__cplusplus)
#define _XOPEN_SOURCE 700   /* SUS v4, POSIX 1003.1 2008-18 (POSIX 2008-18) */
#elif __STDC_VERSION__ >= 201701L
#define _XOPEN_SOURCE 800   /* SUS v4, POSIX 1003.1 2024 (POSIX 2024) */
#elif __STDC_VERSION__ >= 199901L
#define _XOPEN_SOURCE 700   /* SUS v4, POSIX 1003.1 2008-18 (POSIX 2008-18) */
#else
#define _XOPEN_SOURCE 500   /* SUS v2, POSIX 1003.1 1997 */
#endif /* __STDC_VERSION__ */
#endif /* !_XOPEN_SOURCE && !_POSIX_C_SOURCE */

#endif /* DBD_IX_POSIXVER_H */
