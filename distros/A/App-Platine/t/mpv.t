#!/usr/bin/env perl

# Tests with a false mpv: see server.pl

use strict;
use warnings;
use FindBin qw ($Bin);

our $player = 'mpv';

do "$Bin/server.pl" or die ($@ || $!);
