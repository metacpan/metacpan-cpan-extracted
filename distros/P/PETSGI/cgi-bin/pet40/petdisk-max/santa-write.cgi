#!/usr/bin/perl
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
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
use PETSGI::BrowserInfo qw(browser_info);
exit if browser_info(
    view => 'santa',
    title => 'Santa\'s Good List',
    description => 'A Christmas-themed writable PET application using fictional records and SQLite data shared with the X16 edition. Use a write-enabled firmware backend.',
    platform => 'pet40',
    device => 9,
    writable => 1,
    program => 'SANTA',
);
use PETSGI;
use PETSGI::App::PETSanta;
use PETSGI::Target::PET40;
my $base = "$FindBin::RealBin/../../..";
PETSGI->run(binding=>'petdisk-max', app=>PETSGI::App::PETSanta->new(
    target=>PETSGI::Target::PET40->new(default_device=>9),
    writable=>1,
    db=>$ENV{PETSGI_SANTA_DB} || "$base/santa/good-list.sqlite",
    cache=>$ENV{PETSGI_CACHE} || "$base/santa/cache-pet-write",
));
