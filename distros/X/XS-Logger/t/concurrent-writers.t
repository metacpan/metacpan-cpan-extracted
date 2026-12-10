#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;
use File::Slurp qw{read_file};

use XS::Logger;

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );

# writers in parallel: each line must be written whole while the lock is held
foreach my $mode (qw{function method}) {
    my $logfile = $tmp->dirname . "/$mode.log";
    my @pids;
    foreach my $id ( 'a' .. 'h' ) {
        my $pid = fork // die "fork: $!";
        if ( !$pid ) {
            open( STDERR, '>', '/dev/null' ) or die "stderr: $!";
            my $msg = $id x 9_000;
            if ( $mode eq 'function' ) {
                $XS::Logger::PATH_FILE = $logfile;
                XS::Logger::info($msg) for 1 .. 100;
            }
            else {
                my $log = XS::Logger->new( { path => $logfile, quiet => 1, color => 0 } );
                $log->info($msg) for 1 .. 100;
            }
            exit 0;
        }
        push @pids, $pid;
    }
    waitpid $_, 0 for @pids;

    my @lines = read_file($logfile);
    is scalar @lines, 8 * 100, "$mode mode: one line per message";
    my @torn = grep { !/\] ([a-h])\1{8999}\n\z/ } @lines;
    is scalar @torn, 0, "$mode mode: no line interleaved with another writer";
}

done_testing;
