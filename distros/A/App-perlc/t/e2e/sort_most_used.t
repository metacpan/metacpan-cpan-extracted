#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

# Lib dir: Core.pm fails to compile; Mid uses it, App uses Mid, Other uses it.
# Natural sort checks App first, so Core's error comes behind App and Mid.
my $lib_dir = make_lib_dir(
    {   'App.pm'   => "package App;\nuse strict;\nuse warnings;\nuse Mid;\n1;\n",
        'Core.pm'  => "package Core;\nuse strict;\nuse warnings;\nsub oops { \$undeclared = 1 }\n1;\n",
        'Mid.pm'   => "package Mid;\nuse strict;\nuse warnings;\nuse Core;\n1;\n",
        'Other.pm' => "package Other;\nuse strict;\nuse warnings;\nuse Core;\n1;\n",
    }
);

subtest 'a broken core package fails on its own' => sub {
    my @cases = (
        {   test_name            => 'natural sort: through the facade',
            args                 => [],
            expected_trace_files => [qw(Core.pm Mid.pm Mid.pm App.pm App.pm)],
        },
        {   test_name            => 'SortMostUsed: checked first',
            args                 => [qw(--plugin App::perlc::Plugin::SortMostUsed)],
            expected_trace_files => [qw(Core.pm)],
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name            = delete $case->{test_name}            // confess 'test_name is required';
        my $args                 = delete $case->{args}                 // confess 'args is required';
        my $expected_trace_files = delete $case->{expected_trace_files} // confess 'expected_trace_files is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib_dir, @$args );

        # Lib dir file named on each line of the error, in order
        my @trace_files = $result->{stderr} =~ m{/(\w+[.]pm) line \d+}g;

        isnt( $result->{exit}, 0, "$test_name: fails" );
        is( \@trace_files, $expected_trace_files, "$test_name: error names these files" ) or diag $result->{stderr};
    }
};
