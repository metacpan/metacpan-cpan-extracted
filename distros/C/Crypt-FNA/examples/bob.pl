#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib grep { -f "$_/Crypt/FNA.pm" } "$RealBin/lib", "$RealBin/../lib";
use Crypt::FNA 0.74;
use Crypt::FNA::ExampleChat qw(avvia_peer);

# Bob si collega all'indirizzo di Alice.
avvia_peer('B', $RealBin);
