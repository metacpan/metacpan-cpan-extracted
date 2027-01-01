/*
 * vim: set ts=4 sw=4 et:
 *
 * File:        esqlcver.ec
 * Description: Verify that library is built with correct version of ESQL/C
 *
 * Copyright 1998-2003 Jonathan Leffler
 * Copyright 2026      HCL Technologies Ltd.  All rights reserved.
 *
 * You may distribute under the terms of either the GNU General Public
 * License or the Artistic License, as specified in the Perl README file.
 */

#ifdef HAVE_CONFIG_H
#include "config.h"
#endif /* HAVE_CONFIG_H */

#include "esqlutil.h"

int ESQLC_VERSION_CHECKER(void)
{
    return(ESQLC_VERSION);
}
