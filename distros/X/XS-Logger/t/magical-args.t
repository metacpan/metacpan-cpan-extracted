#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use XS::Logger;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

{ package Counted;
    our $fetches = 0;
    sub TIESCALAR { my ( $class, $v ) = @_; return bless \$v, $class }
    sub FETCH     { ++$fetches; return ${ $_[0] } }
}

my $tmp     = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $logfile = $tmp->dirname . '/tied.log';
my $log     = XS::Logger->new( { path => $logfile, quiet => 1, color => 0 } );

my @cases = (
    [ 'tied single argument', sub { tie my $t, 'Counted', 'tied message'; $log->info($t) },              'tied message' ],
    [ 'tied argument',        sub { tie my $t, 'Counted', 'tiedval';      $log->info( "v=%s", $t ) },    'v=tiedval' ],
    [ 'tied format',          sub { tie my $t, 'Counted', 'n=%d';         $log->info( $t, 42 ) },        'n=42' ],
    [ 'tied function call',   sub { tie my $t, 'Counted', 'fn %s';        XS::Logger::info( $t, "ok" ) }, 'fn ok' ],
);

$XS::Logger::PATH_FILE = $logfile;
foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    local $Counted::fetches = 0;
    ok lives { $code->() }, "$name: logged without croaking" or diag $@;
    is $Counted::fetches, 1, "$name: FETCH called once";
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => $expect, test => "$name: the fetched value is logged" );
}

{
    my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
        our @a = ("later" x 10);
        { package Ov; use overload '""' => sub { @main::a = (); "x" } }
        package main;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        $log->info("%s %s", bless({}, 'Ov'), $main::a[0]);
        print "OK\n";}, $tmp->dirname . '/argfree.log' );
    is $status, 0, 'argument freed by an earlier overload: child exits cleanly' or diag $out;
    logfile_last_line_like( $tmp->dirname . '/argfree.log', level => 'INFO', color => 0, msg => 'x ' . ( 'later' x 10 ), test => 'argument freed by an earlier overload: value at the call is logged' );
}

done_testing;
