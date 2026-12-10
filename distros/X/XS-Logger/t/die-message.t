#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use XS::Logger;

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $log = XS::Logger->new( { path => $tmp->dirname . '/die.log', quiet => 1, color => 0 } );
$XS::Logger::PATH_FILE = $tmp->dirname . '/fn.log';

my @cases = (
    [ 'NUL bytes kept',             sub { $log->die("a\0b\0c") },             "a\0b\0c" ],
    [ 'UTF-8 kept',                 sub { $log->die("caf\x{e9} \x{263a}") },  "caf\x{e9} \x{263a}" ],
    [ 'UTF-8 argument kept',        sub { $log->panic( "%s!", "\x{263a}" ) }, "\x{263a}!" ],
    [ 'format characters in arg',   sub { $log->die( "x %s y", "%s%s%p" ) },  'x %s%s%p y' ],
    [ 'function mode',              sub { XS::Logger::fatal("q\0\x{263a}") }, "q\0\x{263a}" ],
    [ 'no message',                 sub { $log->die() },                      '' ],
);

foreach my $case (@cases) {
    my ( $name, $code, $msg ) = @$case;
    ok !eval { $code->(); 1 }, "$name: croaks";
    like $@, qr{\Aexit level \[(?:error|fatal)\] \[pid=$$\] \(\Q$msg\E\)\n\z}, "$name: message carried whole";
}

done_testing;
