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

# an argument's overload grows or frees the format SV while it is expanded
my @cases = (
    [ 'format grown',  q{our $f = "%s|%s|" . ("A" x 64)}, q{$main::f .= "B" x 100000}, 'x|y|' . ( 'A' x 64 ) ],
    [ 'format freed',  q{our $f = "%s" . ("A" x 200) . "%s"}, q{undef $main::f; $main::f = 1}, 'x' . ( 'A' x 200 ) . 'y' ],
);

my $n = 0;
foreach my $case (@cases) {
    my ( $name, $init, $action, $expect ) = @$case;
    my $logfile = $tmp->dirname . '/format-' . ++$n . '.log';
    my ( $status, $out ) = run_perl( qq{use strict; use warnings; use XS::Logger;
        $init;
        { package Ov; use overload '""' => sub { $action; "x" } }
        package main;
        my \$log = XS::Logger->new({ path => \$ARGV[0], quiet => 1, color => 0 });
        \$log->info(\$main::f, bless({}, 'Ov'), "y");
        print "OK\\n";}, $logfile );
    is $status, 0, "$name: child exits cleanly" or diag $out;
    like $out, qr{^OK$}m, "$name: call returns";
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => $expect, test => "$name: the format as it was at the call is used" );
}

done_testing;
