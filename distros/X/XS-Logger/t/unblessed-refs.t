#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

# an unblessed reference called as a logger: each case runs in a child, a crash fails one test
my @refs = ( '\my $x', '\"str"', '\1.5', '\42', '\undef', '[]', '{}', 'sub {}', '\\\\1', 'qr/x/' );
my @calls = (
    [ 'get_level',     'XS::Logger::get_level(%s)' ],
    [ 'get_file_path', 'XS::Logger::get_file_path(%s)' ],
    [ 'set_level',     'XS::Logger::set_level(%s, 1)' ],
    [ 'DESTROY',       'XS::Logger::DESTROY(%s); die "not an XS::Logger object\n"' ],
);

foreach my $ref (@refs) {
    foreach my $call (@calls) {
        my ( $name, $tmpl ) = @$call;
        my $code = sprintf $tmpl, $ref;
        my ( $status, $out ) = run_perl( qq{use strict; use warnings; use XS::Logger;
            eval { $code; 1 } and print "no croak\\n"; print "err=\$@";} );
        is $status, 0, "$name($ref): child exits cleanly" or diag $out;
        like $out, qr{^err=not an XS::Logger object}, "$name($ref): refused";
    }
}

done_testing;
