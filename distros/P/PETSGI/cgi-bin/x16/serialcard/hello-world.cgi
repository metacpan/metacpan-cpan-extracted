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
    standalone_id=>'x16-serial-hello-world',
    title => 'PETSGI Hello World',
    description => 'A live demonstration of tokenized BASIC generated and delivered by Perl.',
    platform => 'x16',
    client => 'PETSGI-X16.PRG',
    download => '/downloads/PETSGI-X16.zip',
);
use POSIX qw(strftime);
use PETSGI;
use PETSGI::ExampleContent ();
use PETSGI::Page qw(page text menu go back text_file);

sub timestamp {
    return 'UTC: ' . strftime('%Y-%m-%d %H:%M:%S', gmtime);
}

sub reading {
    my ($name, $author) = @_;
    return page {
        my $source=PETSGI::ExampleContent::load("$FindBin::RealBin/../../../server/x16/apps/hello-world/readings/$name.txt",$name);
        text_file(\$source, author => $author);
        menu('B' => ['BACK TO ABOUT', back(page => 'about')]);
    };
}

PETSGI->run_x16_pages(
    hello => sub { page { text 'HELLO FROM PETSGI!'; text timestamp(); } },
    menu => sub {
        page {
            text 'HELLO FROM PETSGI!';
            menu(
                '1' => ['SHOW SERVER TIME', go(page => 'time')],
                'A' => ['ABOUT PETSGI', go(page => 'about')],
                'Q' => ['QUIT'],
            );
        };
    },
    about => sub {
        page {
            text 'ABOUT PETSGI';
            text 'TWO SAMPLE READINGS';
            menu(
                '1' => ['RERUM NOVARUM', go(page => 'rerum-novarum')],
                '2' => ['MAGNIFICA HUMANITAS', go(page => 'magnifica-humanitas')],
                'B' => ['BACK TO MAIN MENU', back(page => 'menu')],
            );
        };
    },
    'rerum-novarum'      => sub { reading('rerum-novarum', 'POPE LEO XIII') },
    'magnifica-humanitas' => sub { reading('magnifica-humanitas', 'POPE LEO XIV') },
    time => sub { page { text timestamp(); } },
);
