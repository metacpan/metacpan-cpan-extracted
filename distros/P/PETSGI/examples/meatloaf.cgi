#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";

use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::Meatloaf;

my $root = $ENV{PETSGI_ROOT} || "$ENV{HOME}/petsgi-files";

PETSGI->run(
    binding => PETSGI::Binding::Meatloaf->new(
        header    => $ENV{PETSGI_HEADER} || 'PETSGI ARCHIVE',
        base_path => $ENV{PETSGI_BASE_PATH} || '',
    ),
    app => PETSGI::App::Files->new(
        root    => $root,
        profile => 'meatloaf',
    ),
);
