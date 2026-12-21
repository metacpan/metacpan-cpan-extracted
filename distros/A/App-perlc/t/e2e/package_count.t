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

# Lib dir: Counter, a plugin printing package_count in its runtime hooks;
# App, and App::Model beneath the namespace App::
my $lib_dir = make_lib_dir(
    {   'Counter.pm' => <<'END_OF_PM',
package Counter;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_setup { print "on_runtime_setup @{[ $_[0]->runtime->package_count ]}\n" }
sub on_runtime_postprocess_use { print "on_runtime_postprocess_use @{[ $_[0]->runtime->package_count ]}\n" }
1;
END_OF_PM
        'App.pm'       => "package App;\nuse strict;\nuse warnings;\n1;\n",
        'App/Model.pm' => "package App::Model;\nuse strict;\nuse warnings;\n1;\n",
    }
);

subtest 'runtime->package_count' => sub {
    my @cases = (
        {   test_name              => 'every package',
            options                => [ '--plugin' => 'Counter' ],
            expected_package_count => 3,
        },
        {   test_name              => 'a package ignored',
            options                => [ '--plugin' => 'Counter', '--ignore' => 'App::Model' ],
            expected_package_count => 2,
        },
        {   test_name              => 'a configuration reading like a use',
            options                => [ '--plugin' => 'Counter=BEGIN { 1 } use App::Fake ();' ],
            expected_package_count => 3,
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name              = delete $case->{test_name}              // confess 'test_name is required';
        my $options                = delete $case->{options}                // confess 'options is required';
        my $expected_package_count = delete $case->{expected_package_count} // confess 'expected_package_count is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib_dir, @$options );

        is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};

        # Same count from the start, one postprocess per package used
        my @expected_lines = (
            "on_runtime_setup $expected_package_count",
            ("on_runtime_postprocess_use $expected_package_count") x $expected_package_count,
        );

        is( [ split /\n/, $result->{stdout} ], \@expected_lines, "$test_name: counts the packages used, in every hook" );
    }
};
