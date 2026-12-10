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

# $0 aliased to a number: logging must neither croak nor leave the file locked
foreach my $mode (qw{method function}) {
    my $logfile = $tmp->dirname . "/$mode.log";
    my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger; use Fcntl qw(:flock);
        alarm 20;
        my ($f, $mode) = @ARGV;
        my $log = XS::Logger->new({ path => $f, quiet => 1, color => 0 });
        $XS::Logger::PATH_FILE = $f;
        { no warnings 'once'; local *0 = \1.5;
          $mode eq 'method' ? $log->info("first") : XS::Logger::info("first");
          $mode eq 'method' ? $log->info("second") : XS::Logger::info("second"); }
        open my $fh, '>>', $f or die "open: $!";
        print flock($fh, LOCK_EX | LOCK_NB) ? "unlocked\n" : "locked\n";}, $logfile, $mode );
    is $status, 0, "$mode mode: child exits cleanly" or diag $out;
    like $out, qr{^unlocked$}m, "$mode mode: the log file lock is released";
    like get_logfile_last_line($logfile), qr{ \[1\.5\] second\n\z}, "$mode mode: \$0 logged by its string value";
}

done_testing;
