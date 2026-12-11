#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";

use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::PETdiskMax;

my $root = $ENV{PETSGI_ROOT} || "$ENV{HOME}/petsgi-files";

PETSGI->run(
    binding => PETSGI::Binding::PETdiskMax->new,
    app     => PETSGI::App::Files->new(
        root    => $root,
        profile => 'petdisk-max',
    ),
);
