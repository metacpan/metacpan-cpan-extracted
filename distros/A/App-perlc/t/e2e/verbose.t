#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

my $lib_dir = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );

subtest '--verbose prints each package' => sub {
    plan 2;

    my $result = run_perlc( '--lib', $lib_dir, '--verbose' );
    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/^ +Foo\n/m, 'printing the package' );
};

subtest '--no-verbose switches it off' => sub {
    plan 2;

    my $result = run_perlc( '--lib', $lib_dir, '--verbose', '--no-verbose' );
    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    unlike( $result->{stdout}, qr/Foo/, 'printing no package' );
};
