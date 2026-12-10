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

# run one function-style call in a child perl: a crash fails the test, not the suite
sub log_in_child {
    my ($code) = @_;
    my $logfile = $tmp->dirname() . '/child-' . ++$n . '.log';
    my $script  = qq{use strict; use warnings; use XS::Logger;
        \$XS::Logger::PATH_FILE = \$ARGV[0];
        { package My::Err; use overload '""' => sub { "my error" }, fallback => 1 }
        package main;
        $code; 1;};
    system( $^X, ( map { "-I$_" } @INC ), '-e', $script, $logfile );
    return ( $?, get_logfile_last_line($logfile) );
}

my @cases = (
    [ 'blessed hash',             q{XS::Logger::info(bless { msg => 'x' }, 'MyErr')},           qr{\] MyErr=HASH\(0x[0-9a-f]+\)\n\z} ],
    [ 'blessed scalar ref',       q{XS::Logger::warn(bless \ do { my $v = 1 }, 'My::Bool')},    qr{\] My::Bool=SCALAR\(0x[0-9a-f]+\)\n\z} ],
    [ 'exception object in $@',   q{eval { die bless { code => 500 }, 'My::Exception' }; XS::Logger::error($@)}, qr{\] My::Exception=HASH\(0x[0-9a-f]+\)\n\z} ],
    [ 'overloaded object',        q{XS::Logger::info(bless {}, 'My::Err')},                     qr{\] my error\n\z} ],
);

foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    my ( $status, $line ) = log_in_child($code);
    is $status, 0, "$name: child exits cleanly";
    like $line, $expect, "$name: logged as the message";
}

{
    package My::SubLogger;
    our @ISA = ('XS::Logger');
}

{
    my $logfile = $tmp->dirname() . '/sub.log';
    my $log     = My::SubLogger->new( { path => $logfile, quiet => 1, color => 0 } );
    $log->info("from a subclass");
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'from a subclass', test => 'a subclass object is still the logger' );
}

done_testing;
