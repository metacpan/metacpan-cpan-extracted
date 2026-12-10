#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;
use File::Slurp qw{read_file};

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
        \$XS::Logger::PATH_FILE = \$ARGV[0];
        $code; 1;};
    system( $^X, ( map { "-I$_" } @INC ), '-e', $script, $logfile );
    return ( $?, get_logfile_last_line($logfile) );
}

my @single = (
    [ 'method, %p in the message',       q{$log->info("GET /x/%p.%p.%p.%p failed")},     'GET /x/%p.%p.%p.%p failed' ],
    [ 'method, %s run in the message',   q{$log->info("GET /" . ("%s" x 20) . " failed")}, 'GET /' . ( '%s' x 20 ) . ' failed' ],
    [ 'function, %s run in the message', q{XS::Logger::warn("bad login " . ("%s" x 20))}, 'bad login ' . ( '%s' x 20 ) ],
    [ 'method, %n in the message',       q{$log->info("x%n%n%ny")},                      'x%n%n%ny' ],
);

foreach my $case (@single) {
    my ( $name, $code, $expect ) = @$case;
    my ( $status, $line ) = log_in_child($code);
    is $status, 0, "$name: child exits cleanly";
    like $line, qr{\] \Q$expect\E\n\z}, "$name: message logged literally";
}

{
    my ( $status, $line ) = log_in_child(q{no warnings; $log->warn("GET /x/" . ("%s" x 20) . " failed: %s", "404")});
    is $status, 0, "format with more conversions than arguments: child exits cleanly";
    like $line, qr{\] GET /x/404 failed: \n\z}, "format with more conversions than arguments: missing ones are empty";
}

{
    my $logfile = $tmp->dirname() . '/inline.log';
    my $log     = XS::Logger->new( { path => $logfile, quiet => 1, color => 0 } );

    $log->info("100% done");
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => '100% done', test => 'single argument keeps a literal %' );

    $log->info( "%d%% of %s", 42, "files" );
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => '42% of files', test => 'format with arguments uses sprintf semantics' );

    $log->info("ends with a newline\n");
    is count_lines($logfile), 3, 'a trailing newline is not doubled';
}

{
    my $logfile = $tmp->dirname() . '/filtered.log';
    my $log     = XS::Logger->new( { path => $logfile, quiet => 1, level => XS::Logger::FATAL_LOG_LEVEL() } );

    ok !eval { $log->die( "below level %s", "x" ); 1 }, 'die below the log level still dies';
    like $@, qr{^exit level \[error\] \[pid=[0-9]+\] \(below level x\)}, 'die message carries the formatted text';
}

done_testing;
