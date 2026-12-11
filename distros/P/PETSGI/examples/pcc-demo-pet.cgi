#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";

use PETSGI;
use PETSGI::App::Demo;
use PETSGI::App::Files;
use PETSGI::Binding::PETdiskMax;
use PETSGI::Materializer::File;
use PETSGI::Target::PET40;

my $home = $ENV{HOME} || '/tmp';
my $root = $ENV{PETSGI_ROOT} || "$home/petsgi-files";
my $cache = $ENV{PETSGI_CACHE} || "$home/.petsgi/cache-pet";

my $files = PETSGI::App::Files->new(
    root    => $root,
    profile => 'petdisk-max',
);
my $app = PETSGI::App::Demo->new(
    target       => PETSGI::Target::PET40->new(
        default_device => $ENV{PETSGI_DEVICE} || 10,
    ),
    fallback     => $files,
    materializer => PETSGI::Materializer::File->new(root => $cache, ttl => 30),
);

PETSGI->run(
    binding => PETSGI::Binding::PETdiskMax->new,
    app     => $app,
);
