#!/bin/perl
#
# File:        t98pod.t
# Description: Check the POD files for DBD::Informix
#
# Copyright 2003-2014 Jonathan Leffler
# Copyright 2026      HCL Technologies Ltd.  All rights reserved.

use Test::Pod tests => 10;
use strict;
use warnings;

my $prefix = "./blib/lib";

my @podlist = (
    "Bundle/DBD/Informix.pm",
    "DBD/Informix.pm",
    "DBD/Informix/Configure.pm",
    "DBD/Informix/Defaults.pm",
    "DBD/Informix/GetInfo.pm",
    "DBD/Informix/Metadata.pm",
    "DBD/Informix/Summary.pm",
    "DBD/Informix/TechSupport.pm",
    "DBD/Informix/TestHarness.pm",
    "DBD/Informix/TypeInfo.pm"
);

foreach my $name (@podlist)
{
    my $file = "$prefix/$name";
    my $test = $name;
    $test =~ s%/%::%go;
    $test =~ s%\.pm$%%o;
    pod_file_ok($file, "POD for $test");
}
