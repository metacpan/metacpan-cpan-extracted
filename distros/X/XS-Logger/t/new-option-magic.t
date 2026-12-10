#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

# a tied option value whose FETCH drops the caller's options hash: run in a child, a crash fails one test
my ( $status, $out ) = run_perl( q{use strict; use warnings; use XS::Logger;
    our ($h, $arm);
    { package Opt; sub TIESCALAR { bless [ $_[1] ] } sub FETCH { undef $main::h if $main::arm; $_[0][0] } sub STORE {} }
    package main;
    $h = { color => 0, level => 3, quiet => 1, path => '/dev/null' };
    tie $h->{color}, 'Opt', 0;
    $arm = 1;
    my $l = XS::Logger->new($h);
    print "color=", $l->use_color, " level=", $l->get_level, " quiet=", $l->get_quiet, " path=", $l->get_file_path, "\n";} );
is $status, 0, 'FETCH dropping the options hash: child exits cleanly' or diag $out;
like $out, qr{^color=0 level=3 quiet=1 path=/dev/null$}m, 'FETCH dropping the options hash: every option is still read';

{
    package Opt2;
    sub TIESCALAR { bless [ $_[1] ] }
    sub FETCH     { $_[0][0] }
    sub STORE     { }
}

use XS::Logger;
my %opts = ( path => '/dev/null' );
tie $opts{level}, 'Opt2', 2;
tie $opts{quiet}, 'Opt2', 1;
my $l = XS::Logger->new( \%opts );
is $l->get_level, 2, 'a tied level option is fetched';
is $l->get_quiet, 1, 'a tied quiet option is fetched';

done_testing;
