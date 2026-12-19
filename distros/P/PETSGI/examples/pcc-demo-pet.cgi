#!/usr/bin/env perl
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Brett Estrade
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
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
