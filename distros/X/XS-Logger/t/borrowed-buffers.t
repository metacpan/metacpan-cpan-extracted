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

# an overload that returns a constant XSUB's own SV lends XS::Logger that constant's buffer;
# a later callback (the PATH_FILE FETCH) rewrites the constant: the logged text is the one lent
my $prelude = q{use strict; use warnings; use XS::Logger;
    use constant TEXT => "lent" . ("." x 200);
    our ($cref, $k); BEGIN { $cref = \&TEXT; $k = \(&$cref()); }
    { package Lent; use overload '""' => $cref, fallback => 1; }
    { package Path; sub TIESCALAR { bless [ $_[1] ], $_[0] } sub FETCH { Internals::SvREADONLY(${$main::k}, 0); ${$main::k} = "Q" x 50000; $_[0][0] } }
    { package Name; sub TIESCALAR { bless {}, shift } sub FETCH { bless {}, 'Lent' } sub STORE {} }
    package main;
    tie $XS::Logger::PATH_FILE, 'Path', $ARGV[0];};

my @cases = (
    [ 'message buffer', q{XS::Logger::warn(bless {}, 'Lent');},           qr{\] lent\.{200}\n\z} ],
    [ '$0 buffer',      q{tie $0, 'Name'; XS::Logger::warn("hello");},    qr{ \[lent\.{200}\] hello\n\z} ],
);

my $n = 0;
foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    my $logfile = $tmp->dirname . '/lent-' . ++$n . '.log';
    my ( $status, $out ) = run_perl( "$prelude $code print STDOUT qq{OK\\n};", $logfile );
    is $status, 0, "$name rewritten by the PATH_FILE FETCH: child exits cleanly" or diag $out;
    like get_logfile_last_line($logfile) // '', $expect, "$name rewritten by the PATH_FILE FETCH: the lent text is logged";
}

done_testing;
