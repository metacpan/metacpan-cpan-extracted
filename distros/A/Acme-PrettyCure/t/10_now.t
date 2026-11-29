use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my @now      = map { ref } Acme::PrettyCure->now;
my @dokidoki = map { ref } Acme::PrettyCure->girls('DokiDoki');

is \@now, \@dokidoki, 'now "DokiDoki! Precure"';

done_testing;
