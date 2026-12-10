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

# local() on the referent: the temporary value is not a second owner of the logger
my @cases = (
    [ 'local copy is not a logger', q{
        our $alias; *alias = \$$l;
        { local $alias; my $copy = \$alias;
          print eval { XS::Logger::get_level($copy); 1 } ? "copy is a logger\n" : "copy refused\n";
          XS::Logger::DESTROY($copy); }
        $l->info("after local"); print $l->get_level, "\n";},
        qr{\Acopy refused\n0\n\z} ],
    [ 'blessed local copy', q{
        our $alias; *alias = $l;
        { local $alias; bless \$alias, 'XS::Logger'; }
        $l->info("after local"); print "logged\n";},
        qr{\Alogged\n\z} ],
);

my $n = 0;
foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    my $logfile = $tmp->dirname . '/local-' . ++$n . '.log';
    my ( $status, $out ) = run_perl( qq{use strict; use warnings; use XS::Logger;
        my \$l = XS::Logger->new({ path => \$ARGV[0], quiet => 1, color => 0 }); $code}, $logfile );
    is $status, 0, "$name: child exits cleanly" or diag $out;
    like $out, $expect, "$name: the logger keeps a single owner";
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'after local', test => "$name: the logger still logs" );
}

# a logger reblessed into a class without DESTROY is still freed, its file closed
SKIP: {
    my $fds = -d '/dev/fd' ? '/dev/fd' : -d "/proc/$$/fd" ? "/proc/$$/fd" : undef;
    skip 'no fd directory', 2 unless $fds;
    my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
        my ($f, $fds) = @ARGV;
        sub fds { opendir my $d, $_[0] or die; my @f = grep { /^\d+$/ } readdir $d; scalar @f }
        my $before = fds($fds);
        for (1 .. 50) { my $l = XS::Logger->new({ path => $f, quiet => 1 }); $l->info("x"); bless $l, 'Other'; }
        print "grown=", fds($fds) - $before, "\n";}, $tmp->dirname . '/rebless.log', $fds );
    is $status, 0, 'reblessed logger: child exits cleanly' or diag $out;
    like $out, qr{^grown=[0-2]$}m, 'reblessed logger: its file handle is closed when it is freed';
}

done_testing;
