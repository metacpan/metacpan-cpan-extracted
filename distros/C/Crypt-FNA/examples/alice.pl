#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib grep { -f "$_/Crypt/FNA.pm" } "$RealBin/lib", "$RealBin/../lib";
use Crypt::FNA 0.80;
use Crypt::FNA::ExampleChat qw(avvia_peer);

# Alice attende la connessione di Bob.
avvia_peer('A', $RealBin);
