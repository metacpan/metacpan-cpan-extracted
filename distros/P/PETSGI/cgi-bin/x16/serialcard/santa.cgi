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
    description => 'A Christmas-themed SQLite application for fictional child records, toys and two-list checks.',
    platform => 'x16',
    client => 'PETSGI-SANTA.PRG',
    download => '/downloads/PETSGI-SANTA.zip',
);
use PETSGI::App::Santa;
use PETSGI::Adapter::X16FormCGI;
use PETSGI::Target::X16::Santa;
my $db=$ENV{PETSGI_SANTA_DB}//"$FindBin::RealBin/../../../santa/good-list.sqlite";
my $app=PETSGI::App::Santa->new(db=>$db);
PETSGI::Adapter::X16FormCGI->run(
    get=>sub {$app->get(@_)},
    post=>sub {$app->mutate(@_)},
    render=>\&PETSGI::Target::X16::Santa::render,
);
