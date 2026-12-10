#!/bin/env perl

# core modules only: this test must also run under a system perl older than 5.38
use strict;
use warnings;

use File::Temp;
use Test::More;

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );

# run in a child perl: a crash fails one test, not the suite
sub run_child {
    my ( $code, @args ) = @_;
    my $pid = open( my $fh, '-|' ) // die "fork: $!";
    if ( !$pid ) {
        open( STDERR, '>&', \*STDOUT ) or die "dup: $!";
        exec( $^X, ( map { "-I$_" } @INC ), '-e', $code, @args ) or exit 127;
    }
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    return ( $?, $out );
}

sub logged_message {
    my ($file) = @_;
    open( my $fh, '<', $file ) or return;
    my @lines = <$fh>;
    return ( scalar @lines, $lines[-1] );
}

# a multi-MB message of control characters: escaped once, exactly 4 bytes per character
foreach my $n ( 64, 8_000_000 ) {
    my $logfile = $tmp->dirname . "/large-$n.log";
    my ( $status, $out ) = run_child( q{use strict; use warnings; use XS::Logger;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        $log->info("\x01" x $ARGV[1]); print "OK\n";}, $logfile, $n );
    is $status, 0, "$n control characters: child exits cleanly" or diag substr( $out, 0, 2000 );
    my ( $lines, $last ) = logged_message($logfile);
    is $lines, 1, "$n control characters: one line";
    ok defined $last && $last =~ /\] (?:\\x01)+\n\z/ && length($&) == 4 * $n + 3, "$n control characters: logged as exactly $n escapes";
}

# a tied $0 is fetched once per call, and the logged name is that one value
{
    my $logfile = $tmp->dirname . '/dollar0.log';
    my ( $status, $out ) = run_child( q{use strict; use warnings; use XS::Logger;
        { package Name; my $n = 0; sub TIESCALAR { bless {}, shift } sub FETCH { $n++ % 3 == 1 ? ("L" x 4000) : "s" } sub STORE {} }
        package main;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        tie $0, 'Name';
        $log->info("x"); untie $0; print "OK\n";}, $logfile );
    is $status, 0, 'tied $0: child exits cleanly' or diag substr( $out, 0, 2000 );
    my ( $lines, $last ) = logged_message($logfile);
    like $last, qr/ \[s\] x\n\z/, 'tied $0: the single fetched value is logged';
}

done_testing;
