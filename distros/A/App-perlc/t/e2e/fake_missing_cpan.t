#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

subtest '--fake-missing-cpan with a version in the use' => sub {
    my @cases = (
        {   test_name => 'a version',
            use_line  => 'use Not::Installed::Yet 1.2;',
        },
        {   test_name => 'a version and imports',
            use_line  => 'use Not::Installed::Yet 1.2 qw(foo);',
        },
        {   test_name => 'a v-string and an empty import list',
            use_line  => 'use Not::Installed::Yet v1.2.3 ();',
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $use_line  = $args->get_r('use_line');

        $args->done;

        my $lib_dir = make_lib_dir( { 'NeedsCpan.pm' => "package NeedsCpan;\nuse strict;\nuse warnings;\n$use_line\n1;\n" } );

        my $result = run_perlc( '--lib', $lib_dir, '--fake-missing-cpan', 'Not::Installed::Yet' );

        is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};
        unlike( $result->{stderr}, qr/Ignoring call/, "$test_name: no warning for the version check" );
    }
};
