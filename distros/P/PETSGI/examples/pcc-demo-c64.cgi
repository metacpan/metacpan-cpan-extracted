#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../lib";

use PETSGI;
use PETSGI::App::Demo;
use PETSGI::App::Files;
use PETSGI::Binding::Meatloaf;
use PETSGI::Materializer::File;
use PETSGI::Target::C64;

my $home = $ENV{HOME} || '/tmp';
my $root = $ENV{PETSGI_ROOT} || "$home/petsgi-files";
my $cache = $ENV{PETSGI_CACHE} || "$home/.petsgi/cache-c64";

my $files = PETSGI::App::Files->new(
    root    => $root,
    profile => 'meatloaf',
);
my $app = PETSGI::App::Demo->new(
    target       => PETSGI::Target::C64->new,
    fallback     => $files,
    materializer => PETSGI::Materializer::File->new(root => $cache, ttl => 30),
);

PETSGI->run(
    binding => PETSGI::Binding::Meatloaf->new(
        header    => 'PETSGI PCC DEMO',
        base_path => $ENV{PETSGI_BASE_PATH} || '',
    ),
    app => $app,
);
