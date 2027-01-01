/*
** vim: set ts=4 sw=4 et:
**
** File:        esqlc.h
** Description: Include all relevant ESQL/C type definitions
**
** Copyright 1992-2008 Jonathan Leffler
** Copyright 2026      HCL Technologies Ltd.  All rights reserved.
**
** You may distribute under the terms of either the GNU General Public
** License or the Artistic License, as specified in the Perl README file.
*/

/*
** Include all ESQL/C Headers with prototypes where possible.
**
** All versions of ESQL/C prior to 4.10 of 2013 are truly obsolete and
** no longer supported by this header.  However, the code here does not
** try to detect obsolete versions - YGWYG (You Get What You Get)!
**
** Remembered or known ESQL/C Versions:
** 1.10         1985
** 2.00         1986
** 2.10         (Oct 1986)
** 4.00         (c1987)
** 4.10 - 4.12  (c1988-1994)
** 5.00         (Dec 1990)
** 5.01 - 5.06  (1991-1995)
** 5.07         (Feb 1996)
** 5.08         (UD1 = Jan 1997)
** 5.10         (UC7 = May 1999) Earliest Y2K-compliant version for 5.x
** 5.11         (Dec 2001)
** 5.20         (Sep 2002)
** 6.00         (1994)
** 7.00         (c1995 - Sequent only)
** 7.10 - 7.14  (c1995-1996)
** 7.20 - 7.23  (1996-1997)
** 7.24         (Sep 1997)  Y2K-compliant version for 7.2x
** 8.00         (c1995)
** 8.10         (c1996)
** 9.00         (c1996)
** 9.10         (c1996)
** 9.11         (c1997)
** 9.12         DevSDK 9.12     (Jul 1997)
** 9.13         Client SDK 2.00 (Nov 1997)
** 9.14         Client SDK 2.01 (Feb 1998)
** 9.15         Client SDK 2.02 (UC4 = Oct 1998)
** 9.16         Client SDK 2.10 (Oct 1998)
** 9.20         Client SDK 2.20 (Dec 1998) ?Y2K-compliant version for 9.x?
** 9.21         Client SDK 2.30 (May 1999)
** 9.30         Client SDK 2.40 (Oct 1999)
** 9.40         Client SDK 2.50 (UC2 = Jun 2000)
** 9.50         Client SDK 2.60 (Nov 2000)
** 9.51         Client SDK 2.70 (Apr 2001)
** 9.52         Client SDK 2.80 (Jun 2002)
** 9.53         Client SDK 2.81 (UC2 = May 2003)
** 2.90         Client SDK 2.90 (Nov 2004)
** 2.91         Client SDK 2.91 (internal only?)
** 3.00         Client SDK 3.00 (Jul 2007) IDS 11.10
** 3.50         Client SDK 3.50 (Apr 2008) IDS 11.50
** 3.70         Client SDK 3.70 (Oct 2010) IDS 11.70
** 4.10         Client SDK 4.10 (Mar 2013) IDS 12.10
** 4.50         Client SDK 4.50 (Feb 2019) IDS 14.10
** 15.0         Client SDK 15.0 (xxx 2024) IDS 15.0
*/

#ifndef ESQLC_H
#define ESQLC_H

#ifdef HAVE_CONFIG_H
/*
** Needed to resolve const-ness problems on AIX 4.2, thanks to the ESQL/C
** headers in CSDK 2.10, 2.30, etc.
*/
#include "config.h"
#endif /* HAVE_CONFIG_H */

#ifdef __cplusplus
extern "C" {
#endif /* __cplusplus */

/*
** This code does not attempt to support Microsoft Windows.
** That's another case of YGWYG (You Get What You Get).
*/

/*
** AIX pre-empts the use of loc_t (by declaring a type of that name in
** the header file /usr/include/sys/localedef31.h, as it is entitled to
** do according to POSIX.1, if not ISO C).  The standard workaround is
** to define _H_LOCALEDEF on the compiler command line; doing it in this
** header usually does not work.
*/

/* -- Include Files */

#include <datetime.h>
#include <decimal.h>
#include <locator.h>
#include <sqlca.h>
#include <sqlda.h>
#include <sqlstype.h>
#include <sqltypes.h>
#include <varchar.h>
#include <int8.h>
#include <sqlhdr.h>
#include <sqliapi.h>
#include <value.h>

extern int sqgetdbs(int *ret_fcnt, char **fnames, int fnsize, char *farea, int fasize);

/*
** Supply missing type information for IUS (IDS/UDO) data types.
** Two edged sword; it means you have to test rather carefully in
** your code whether to build with IUS data types or not.
** Test: ESQLC_IUSTYPES for BOOLEAN, INT8, SERIAL8, LVARCHAR +
**       collection, row, distinct, BLOB, CLOB types and UDTs.
** Test: ESQLC_BIGINT for BIGINT and BIGSERIAL.
*/
#include "esql_ius.h"

/*
** JL 2001-01-23:
** Supply machine and version independent type names and printing
** macros.  Use the ixType names in code that should port to 64-bit
** environments with minimal fuss.  Note that int4 etc are defined
** with CSDK 2.30 (ESQL/C 9.21) and later versions.
** Note that the version-dependent headers such as esql4_00.h do not
** need to be modified to use these types -- they are not version
** independent, by definition.
*/
#include "esqltype.h"

/* -- Constant Definitions */

/* A table name may be: database@server:"owner".table */
/* This contains 5 punctuation characters and a null */
/*
** Note that from 9.2 up, identifier names can be much longer -- up to
** 128 bytes each -- and user names can be up to 32 characters.
** Prior versions only allowed 18 characters for table, column,
** database and server names, and only 8 characters for user
** identifiers.
** JL 2004-08-24: Simplify - assume longer names.
*/
#define SQL_NAMELEN 128
#define SQL_USERLEN 32

/*
** Note that a fully specified table name in an SQL statement could be:
** 128       characters database name +
** 128       characters server name +
** (2*128+2) characters table name (all double quotes) +
** (2*32+2)  characters owner name (all double quotes) +
** 4         characters for punctuation and terminal null
** = 584     characters in total.
** Database name and server name cannot contain non-alphanumerics.
*/
#define SQL_TABNAMELEN  (3 * SQL_NAMELEN + SQL_USERLEN + sizeof("@:''."))
#define SQL_COLNAMELEN  (SQL_NAMELEN + 1)

#define loc_mode    lc_union.lc_file.lc_mode
#define sqlva       sqlvar_struct

/* -- Type Definitions */

/*
** Using ifx_loc_t directly with ESQL/C 3.50 generates (bogus) -33014 warnings.
** Continue to use loc_t - under protest.
** On AIX, loc_t is not typedef'd, to avoid conflicts with <sys/localedef32.h>.
** So, patch up the omission, and continue with the other workarounds.
*/
#if defined(ESQLC_AIX_LOC_T) && defined(ESQLC_IFX_LOC_T)
typedef ifx_loc_t loc_t;
#endif /* ESQLC_AIX_LOC_T && ESQLC_IFX_LOC_T */

typedef loc_t           Blob;
typedef struct decimal  Decimal;
typedef struct dtime    Datetime;
typedef struct intrvl   Interval;
typedef struct sqlca_s  Sqlca;
typedef struct sqlda    Sqlda;
typedef struct sqlva    Sqlva;

/* Type for casting dynamic SQL types to LVARCHAR */
typedef void *Lvarchar;

/*
 * ESQL/C Features.
 * These are all essentially redundant - the supported versions of
 * ESQL/C all support all of these features.  'Twas not always thus!
 */
#define ESQLC_STORED_PROCEDURES 1
#define ESQLC_VARIABLE_CURSORS  1
#define ESQLC_CONNECT           1
#define ESQLC_SQLSTATE          1
#define ESQLC_RGETLMSG          1
#define ESQLC_CONNECT_DORMANT   1
#define ESQLC_IUSTYPES          1
#define ESQLC_BIGINT            1

#ifdef __cplusplus
}
#endif /* __cplusplus */

#endif /* ESQLC_H */
