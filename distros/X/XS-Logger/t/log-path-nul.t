#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use XS::Logger;

my $tmp  = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $dir  = $tmp->dirname;
my $path = "$dir/nul.log\0.ignored";

ok !eval { XS::Logger->new( { path => $path, quiet => 1 } ); 1 }, 'path option with a NUL croaks';
like $@, qr{^invalid logfile path: contains NUL}, 'path option: error names the NUL';

ok !eval { XS::Logger->new( { logfile => $path, quiet => 1 } ); 1 }, 'logfile option with a NUL croaks';
like $@, qr{^invalid logfile path: contains NUL}, 'logfile option: error names the NUL';

{
    local $XS::Logger::PATH_FILE = $path;
    ok !eval { XS::Logger::info("x"); 1 }, '$XS::Logger::PATH_FILE with a NUL croaks in function mode';
    like $@, qr{^invalid logfile path: contains NUL}, 'function mode: error names the NUL';

    my $log = XS::Logger->new( { quiet => 1 } );
    ok !eval { $log->info("x"); 1 }, '$XS::Logger::PATH_FILE with a NUL croaks for a logger without a path';
    like $@, qr{^invalid logfile path: contains NUL}, 'object without a path: error names the NUL';
}

ok !-e "$dir/nul.log", 'no truncated file was created';

done_testing;
