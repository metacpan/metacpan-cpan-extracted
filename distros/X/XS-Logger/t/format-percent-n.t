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

my @formats = ( 'a %n b', 'a %2$n b', 'a %-5ln b', 'a %vn', 'a \0 %n', 'a %In', 'a %I64n', 'a %Qn', 'a %2$I32n' );    # \0 becomes a NUL byte in the child

my $n = 0;
foreach my $fmt (@formats) {
    my $logfile = $tmp->dirname . '/n-' . ++$n . '.log';
    my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        my ($x, $y) = (1, 2);
        (my $fmt = $ARGV[1]) =~ s/\\0/\0/g;
        eval { $log->info($fmt, $x, $y); 1 } and print "no croak\n";
        print "err=$@";
        eval { XS::Logger::fatal($fmt, $x, $y); 1 } and print "no croak\n";
        print "err=$@";
        print "x=$x y=$y\n";}, $logfile, $fmt );
    is $status, 0, "'$fmt': child exits cleanly" or diag $out;
    like $out, qr{\Aerr=Invalid log format: %n is not supported at .*\nerr=Invalid log format: %n is not supported at .*\nx=1 y=2\n\z},
        "'$fmt': croaks in method and function mode, arguments untouched";
    ok !-e $logfile, "'$fmt': nothing logged";
}

# conversions spelled so the format scan misses them still croak: the argument copies are read-only
foreach my $fmt ( '%n', '%1$n', '%*n', '%hn', '%ln', '%vn', 'z%z %n', '%1+%n', '%3v%n', '%l$3%nd' ) {
    my $logfile = $tmp->dirname . '/n-' . ++$n . '.log';
    my ( $status, $out ) = run_perl( q{use strict; use warnings; no warnings 'printf'; use XS::Logger;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        my ($v, $w) = (7, 9);
        eval { $log->info($ARGV[1], $v, $w); 1 } and print "logged
";
        print "err=$@v=$v w=$w
";}, $logfile, $fmt );
    is $status, 0, "'$fmt' with arguments: child exits cleanly" or diag $out;
    like $out, qr{\Aerr=(?:Invalid log format: %n is not supported|Modification of a read-only value attempted) at .*
v=7 w=9
\z},
        "'$fmt' with arguments: croaks, arguments untouched";
    ok !-e $logfile, "'$fmt' with arguments: nothing logged";
}

# an argument's overload makes its own copy writable, and the scan misses the %n: the call still croaks
{
    my $logfile = $tmp->dirname . '/writable.log';
    my ( $status, $out ) = run_perl( q{use strict; use warnings; no warnings; use XS::Logger;
        { package Ov; use overload '""' => sub { Internals::SvREADONLY($_[0], 0); $main::cp = \$_[0]; "obj" }, fallback => 1; }
        package main;
        $XS::Logger::PATH_FILE = $ARGV[0];
        eval { XS::Logger::info('%1$s %l-%1$n', bless({}, 'Ov')); 1 } and print "logged\n";
        print "err=$@";}, $logfile );
    is $status, 0, 'copy made writable by its overload: child exits cleanly' or diag $out;
    like $out, qr{\Aerr=Invalid log format: %n is not supported at }, 'copy made writable by its overload: croaks';
    ok !-e $logfile, 'copy made writable by its overload: nothing logged';
}

{
    my $logfile = $tmp->dirname . '/ok.log';
    my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
        my $log = XS::Logger->new({ path => $ARGV[0], quiet => 1, color => 0 });
        $log->info("100%% %s, %%n stays", "done"); print "OK\n";}, $logfile );
    is $status, 0, '%%n: child exits cleanly' or diag $out;
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => '100% done, %n stays', test => '%%n is a literal %n' );
}

done_testing;
