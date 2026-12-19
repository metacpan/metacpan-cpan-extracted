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
    title => 'X16 Files Catalog',
    description => 'Browse reviewed downloadable X16 programs through a native catalog interface.',
    platform => 'x16',
    client => 'PETSGI-X16FILES.PRG',
    download => '/downloads/PETSGI-X16FILES.zip',
);

my $root = "$FindBin::RealBin/../../..";
local $ENV{PETSGI_X16FILES_APP} = "$root/server/x16/apps/x16files";
local $ENV{PETSGI_X16FILES_ROOT} = $ENV{PETSGI_X16FILES_ROOT} // "$root/x16files";
my $result = do "$ENV{PETSGI_X16FILES_APP}/app.pl";
die $@ if $@;
die "load X16 Files application: $!\n" unless defined $result;
