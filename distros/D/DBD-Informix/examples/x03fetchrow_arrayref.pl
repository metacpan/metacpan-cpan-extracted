#!/usr/bin/env perl
#
# File:        x03fetchrow_arrayref.pl
# Description: DBD::Informix Example 3 - fetchrow_arrayref
#
# Copyright 1998 Jonathan Leffler
# Copyright 2000 Informix Software Inc
# Copyright 2002 IBM
# Copyright 2026 HCL Technologies Ltd.  All rights reserved.

use strict;
use warnings;
use DBI;

printf("DEMO1 Sample DBD::Informix Program running.\n");
printf("Variant 2: using fetchrow_arrayref()\n");
my($dbh) = DBI->connect("DBI:Informix:stores7") or die;
my($sth) = $dbh->prepare(q%
    SELECT fname, lname FROM customer WHERE lname < 'C'%) or die;
$sth->execute() or die;
my($row);
while ($row = $sth->fetchrow_arrayref())
{
  printf("%s %s\n", $$row[0], $$row[1]);
}
#undef $sth;
$dbh->disconnect();
printf("\nDEMO1 Sample Program over.\n\n");
