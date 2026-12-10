#!/bin/env perl

# core modules only: this test must run under a system perl built with ithreads
use strict;
use warnings;

use Config;
use File::Temp;
use Test::More;

plan skip_all => 'perl without ithreads' unless $Config{useithreads};

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );

# each case runs in a child perl: a crash fails one test, not the suite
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

my @cases = (
    [ 'XS::Logger class', '' ],
    [ 'reblessed into another class', q{bless $l, 'Other';} ],
    [ 'referent assigned a glob', q{$$l = *STDOUT;} ],
);

foreach my $case (@cases) {
    my ( $name, $rebless ) = @$case;
    my ( $status, $out ) = run_child( qq{use strict; use warnings; use threads; use XS::Logger;
        my \$l = XS::Logger->new({ path => \$ARGV[0], quiet => 1 });
        \$l->info("parent before");
        $rebless
        my \$seen = threads->create(sub { eval { XS::Logger::get_level(\$l); 1 } ? "a logger" : "no logger" })->join;
        bless \$l, 'XS::Logger';
        \$l->info("parent after");
        print "thread saw \$seen\\n";}, $tmp->dirname . '/thread.log' );
    is $status, 0, "$name: child exits cleanly" or diag $out;
    like $out, qr{^thread saw no logger$}m, "$name: the thread gets no copy of the logger";
}

{
    my ( $status, $out ) = run_child( q{use strict; use warnings; use threads; use XS::Logger;
        my $r = threads->create(sub { my $t = XS::Logger->new({ path => $ARGV[0], quiet => 1 }); $t->info("in thread"); $t->get_level })->join;
        print "thread logger level=$r\n";}, $tmp->dirname . '/own.log' );
    is $status, 0, 'a logger created in a thread: child exits cleanly' or diag $out;
    like $out, qr{^thread logger level=0$}m, 'a logger created in a thread works';
}

done_testing;
