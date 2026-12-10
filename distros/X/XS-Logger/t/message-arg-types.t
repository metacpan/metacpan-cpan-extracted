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

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $n   = 0;

# run one logging snippet in a child perl: a crash fails the test, not the suite
sub log_in_child {
    my ($code) = @_;
    my $logfile = $tmp->dirname() . '/child-' . ++$n . '.log';
    my $script  = qq{use strict; use warnings; use XS::Logger;
        my \$log = XS::Logger->new({ path => \$ARGV[0], quiet => 1, color => 0 });
        $code; 1;};
    system( $^X, ( map { "-I$_" } @INC ), '-e', $script, $logfile );
    return ( $?, get_logfile_last_line($logfile) );
}

my @cases = (
    [ '%s with an integer',            q{$log->info("user=%s", 12345)},                      'user=12345' ],
    [ '%s with a numified string',     q{my $a = "42"; my $x = $a + 0; $log->info("age=%s", $a)}, 'age=42' ],
    [ '%s with a float',               q{$log->info("ratio=%s", 1.5)},                       'ratio=1.5' ],
    [ '%d with a string',              q{no warnings; $log->info("id=%d", "abc")},          'id=0' ],
    [ '%d with a numeric string',      q{$log->info("id=%d", "17")},                         'id=17' ],
    [ '%.2f with a float',             q{$log->info("v=%.2f", 1.56789)},                     'v=1.57' ],
    [ '%s mixed with %d',              q{$log->info("%s-%d-%s", 1, "2", 3.25)},              '1-2-3.25' ],
);

foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    my ( $status, $line ) = log_in_child($code);
    is $status, 0, "$name: child exits cleanly";
    like $line, qr{\] \Q$expect\E\n\z}, "$name: argument converted by its conversion";
}

done_testing;
