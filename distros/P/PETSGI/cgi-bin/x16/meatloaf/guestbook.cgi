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
    title => q{Christmas Guestbook}, description => 'Read and sign the shared community guestbook.',
    platform => 'meatloaf', view => 'guestbook', shortcode => 'X16GUESTBOOK',
);
use PETSGI::App::Guestbook;
use PETSGI::Adapter::X16FormCGI;
use PETSGI::Target::X16::Guestbook;
use PETSGI::Target::X16::MeatloafForm ();
# Explicit, administrator-selected destination and existing private database.
# Never construct a follow-up URL from the incoming Host header.
my $db=$ENV{PETSGI_GUESTBOOK_DB};
my $url=$ENV{PETSGI_MEATLOAF_URL};
unless (defined $db && $db =~ m{\A/} && -f $db &&
        PETSGI::Target::X16::MeatloafForm::valid_url($url)) {
    CGI::Tiny::cgi {
        $_->set_response_status(503);
        $_->set_response_type('text/plain');
        $_->render(text => 'PETSGI application needs its private database and canonical URL configured.');
    };
    exit;
}
my $app=PETSGI::App::Guestbook->new(db=>$db,platform=>'x16',interface=>'meatloaf');
my $unit=$ENV{PETSGI_MEATLOAF_UNIT} // 10;
PETSGI::Adapter::X16FormCGI->run(
    meatloaf=>1,unit=>$unit,
    client_name=>'PETSGI-GUESTBOOK.PRG',
    get=>sub {$app->get(@_)},
    post=>sub {$app->mutate(@_)},
    render=>sub { PETSGI::Target::X16::Guestbook::render($_[0],meatloaf=>1,url=>$url,unit=>$_[1]) },
);
