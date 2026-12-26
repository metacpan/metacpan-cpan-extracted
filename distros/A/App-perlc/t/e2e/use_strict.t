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

subtest 'warns about a package whose file does not say use strict, and still passes' => sub {
    my @cases = (
        {   test_name         => 'use strict at the top',
            files             => { 'App.pm' => "package App;\nuse strict;\n1;\n" },
            expected_warnings => [],
        },
        {   test_name         => 'no strict',
            files             => { 'App.pm' => "package App;\n1;\n" },
            expected_warnings => ['        warning: no strict in App'],
        },
        {   test_name         => 'strict from use v5.12',
            min_perl          => 5.012,
            files             => { 'App.pm' => "package App;\nuse v5.12;\n1;\n" },
            expected_warnings => ['        warning: no strict in App'],
        },
        {   test_name => q{strict from another module's import},
            files     => {
                'App.pm'      => "package App;\nuse MyStrict;\n1;\n",
                'MyStrict.pm' => "package MyStrict;\nuse strict;\nsub import { strict->import }\n1;\n",
            },
            expected_warnings => ['        warning: no strict in App'],
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args              = Local::NamedArgs->new(%$case);
        my $test_name         = $args->get_r('test_name');
        my $min_perl          = $args->get_o( 'min_perl', 0 );
        my $files             = $args->get_r('files');
        my $expected_warnings = $args->get_r('expected_warnings');

        $args->done;

    SKIP: {
            skip "$test_name: needs Perl $min_perl", 2 if $] < $min_perl;

            my $lib_dir = make_lib_dir($files);
            my $result  = run_perlc( '--lib', $lib_dir, '--plugin', 'App::perlc::Plugin::UseStrict' );

            my @warnings = grep {/warning:/x} split /\n/x, $result->{stderr};

            is( $result->{exit}, 0,                  "$test_name: passes" ) or diag $result->{stderr};
            is( \@warnings,      $expected_warnings, "$test_name: warns only without its own use strict" );
        }
    }
};
