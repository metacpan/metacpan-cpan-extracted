#!/usr/bin/env perl
#
# File:        x07fetchrow_array.pl
# Description: DBD::Informix Example 2 - fetchrow_array
#
# Copyright 1998 Jonathan Leffler
# Copyright 2000 Informix Software Inc
# Copyright 2002 IBM
# Copyright 2026 HCL Technologies Ltd.  All rights reserved.

use strict;
use warnings;
use DBI;

printf("DEMO1 Sample DBD::Informix Program running.\n");
printf("Variant 5: using fetchrow_array() into variable list\n");
my($dbh) = DBI->connect("DBI:Informix:stores7") or die;
my($sth) = $dbh->prepare(q%
    SELECT fname, lname FROM customer WHERE lname < 'C'%) or die;
$sth->execute() or die;
my($fname, $lname);
while (($fname, $lname) = $sth->fetchrow_array())
{
  printf("%s %s\n", $fname, $lname);
}
#undef $sth;
$dbh->disconnect();
printf("\nDEMO1 Sample Program over.\n\n");
