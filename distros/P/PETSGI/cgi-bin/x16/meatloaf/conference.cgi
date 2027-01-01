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
    standalone_id=>'x16-conference', standalone_note=>'Self-contained introduction only; no live DISK/ archive.',
    title => 'PETSGI Conference Demo',
    shortcode => 'X16PETSGI',
    description => 'Load the executable conference demo. The read-only directory is available at /DISK/.',
    platform => 'meatloaf',
);
use PETSGI;
use PETSGI::App::Conference;
use PETSGI::Target::X16;
use PETSGI::Binding::Meatloaf;

my $base = "$FindBin::RealBin/../../..";
PETSGI->run(
    binding => PETSGI::Binding::Meatloaf->new(
        target => 'x16', base_path => $ENV{SCRIPT_NAME} || '',
        entrypoint => 'PCCDEMO.PRG', directory_prefix => 'DISK',
    ),
    app => PETSGI::App::Conference->new(
        target => PETSGI::Target::X16->new,
        root => $ENV{PETSGI_ROOT} || "$base/conference/x16",
        template => "$base/server/conference/about.txt",
        ($ENV{PETSGI_IEC_CACHE} ? (cache=>$ENV{PETSGI_IEC_CACHE},cache_max_entries=>1024):()),
    ),
);
