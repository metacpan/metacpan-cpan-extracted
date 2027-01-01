#!/usr/bin/env perl
#
# File:        x06chopblanks.pl
# Description: DBD::Informix Example 6 - ChopBlanks attribute (cf Example 1)
#
# Copyright 1998 Jonathan Leffler
# Copyright 2000 Informix Software Inc
# Copyright 2002 IBM
# Copyright 2026 HCL Technologies Ltd.  All rights reserved.

use strict;
use warnings;
use DBI;

my $dbh = DBI->connect("DBI:Informix:stores7");
$dbh->{ChopBlanks} = 1;
my $sth = $dbh->prepare(q%SELECT Fname, Lname, Phone FROM Customer WHERE Customer_num > ?%);
$sth->execute(106);
my $ref = $sth->fetchall_arrayref();
foreach my $row (@$ref)
{
    print "Name: $$row[0] $$row[1], Phone: $$row[2]\n";
}
$dbh->disconnect;
