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
    view => 'guestbook',
    title => 'Christmas Guestbook',
    description => 'A Christmas-themed guestbook powered by Perl and SQLite.',
    platform => 'x16',
    client => 'PETSGI-GUESTBOOK.PRG',
    download => '/downloads/PETSGI-GUESTBOOK.zip',
);
use PETSGI::App::Guestbook;
use PETSGI::Adapter::X16FormCGI;
use PETSGI::Target::X16::Guestbook;
my $db=$ENV{PETSGI_GUESTBOOK_DB}//"$FindBin::RealBin/../../../guestbook/guestbook.sqlite";
my $app=PETSGI::App::Guestbook->new(db=>$db,platform=>'x16',interface=>'serialcard');
PETSGI::Adapter::X16FormCGI->run(
    client_name=>'PETSGI-GUESTBOOK.PRG',
    get=>sub {$app->get(@_)},
    post=>sub {$app->mutate(@_)},
    render=>\&PETSGI::Target::X16::Guestbook::render,
);
