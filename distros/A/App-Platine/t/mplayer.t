#!/usr/bin/env perl

# Tests with a false mplayer: see server.pl

use strict;
use warnings;
use FindBin qw ($Bin);

our $player = 'mplayer';

do "$Bin/server.pl" or die ($@ || $!);
