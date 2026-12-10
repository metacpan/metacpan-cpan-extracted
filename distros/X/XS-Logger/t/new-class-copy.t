#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

# an option FETCH reassigns the class string new() was called with; run in a child, a crash fails one test
my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
    our @keep;
    { package Opt; sub TIESCALAR { bless {}, shift } sub FETCH { $main::c = "Z" x 100000; push @main::keep, map { "W" x 50 } 1 .. 2000; 1 } }
    package main;
    our $c = "My::Logger::" . ("y" x 40);
    { no strict 'refs'; @{"${c}::ISA"} = ('XS::Logger'); }
    my $class = "My::Logger::" . ("y" x 40);
    my %o = ( path => '/dev/null' );
    tie $o{level}, 'Opt';
    my $log = XS::Logger::new($c, \%o);
    print ref($log) eq $class ? "same class\n" : "other class: " . substr(ref($log), 0, 60) . "\n";} );
is $status, 0, 'class string replaced during new(): child exits cleanly' or diag $out;
like $out, qr{^same class$}m, 'class string replaced during new(): blessed into the class it was called with';

done_testing;
