#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );

# an argument's overload drops or destroys the logger while the message is built
my @cases = (
    [ 'last reference dropped', q{undef $main::log}, qr{^OK$}m, 'x' ],
    [ 'explicit DESTROY',       q{$main::log->DESTROY}, qr{^croaked: not an XS::Logger object}m, undef ],
);

foreach my $case (@cases) {
    my ( $name, $action, $expect, $logged ) = @$case;
    my $logfile = $tmp->dirname . "/self-free-$name.log";
    my ( $status, $out ) = run_perl( qq{use strict; use warnings; use XS::Logger;
        our \$log = XS::Logger->new({ path => \$ARGV[0], quiet => 1, color => 0 });
        { package Ov; use overload '""' => sub { $action; "x" } }
        package main;
        eval { \$main::log->info("%s", bless({}, 'Ov')); 1 } or print "croaked: \$@";
        print "OK\\n";}, $logfile );
    is $status, 0, "$name: child exits cleanly" or diag $out;
    like $out, $expect, "$name: expected outcome";
    if ( defined $logged ) {
        logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => $logged, test => "$name: message logged" );
    }
}

done_testing;
