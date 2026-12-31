#!/usr/bin/env perl

use strict;
use warnings;

use FindBin qw ($Bin);
use lib $Bin, "$Bin/../lib";

use clickable;

exit ('clickable'->run (@ARGV));
