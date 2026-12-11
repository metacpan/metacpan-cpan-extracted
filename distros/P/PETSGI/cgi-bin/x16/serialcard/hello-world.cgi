#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
use POSIX qw(strftime);
use PETSGI;
use PETSGI::Page qw(page text menu go back text_file);

sub timestamp {
    return 'UTC: ' . strftime('%Y-%m-%d %H:%M:%S', gmtime);
}

sub reading {
    my ($name, $author) = @_;
    return page {
        text_file("$FindBin::RealBin/../../../server/x16/apps/hello-world/readings/$name.txt", author => $author);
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
            text 'TWO SOURCES IN CATHOLIC SOCIAL TEACHING';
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
