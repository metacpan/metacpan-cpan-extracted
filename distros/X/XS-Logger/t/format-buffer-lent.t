#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

my $tmp     = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $logfile = $tmp->dirname . '/pattern.log';

# the format's overload lends a constant's own buffer; an argument's overload rewrites that constant
my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
    use constant PAT => "%s" . ("." x 200) . "%s";
    our ($cref, $k); BEGIN { $cref = \&PAT; $k = \(&$cref()); }
    { package Fmt; use overload '""' => $cref, fallback => 1; }
    { package Arg; use overload '""' => sub { Internals::SvREADONLY(${$main::k}, 0); ${$main::k} = "Q" x 50000; "a" }, fallback => 1; }
    package main;
    my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
    $log->info(bless({}, 'Fmt'), bless({}, 'Arg'), "b"); print "OK\n";}, $logfile );
is $status, 0, 'format buffer rewritten during formatting: child exits cleanly' or diag $out;
logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'a' . ( '.' x 200 ) . 'b', test => 'format buffer rewritten during formatting: the format at the call is used' );

done_testing;
