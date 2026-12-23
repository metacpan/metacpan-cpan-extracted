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

# Finisher: a plugin printing each package used and the finish.  App, and
# App::Model beneath it.
my %files = (
    'Finisher.pm' => <<'END_OF_PM',
package Finisher;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_postprocess_use { print "on_runtime_postprocess_use @{[ $_[1]->pkg ]}\n" }
sub on_runtime_finish { print "on_runtime_finish\n" }
1;
END_OF_PM
    'App.pm' => "package App;\nuse strict;\nuse warnings;\n1;\n",
);

subtest 'on_runtime_finish' => sub {
    my @cases = (
        {   test_name      => 'every package compiles',
            app_model_code => "package App::Model;\nuse strict;\nuse warnings;\n1;\n",
            expected_exit  => 0,
            expected_lines => [
                'on_runtime_postprocess_use App',
                'on_runtime_postprocess_use Finisher',
                'on_runtime_postprocess_use App::Model',
                'on_runtime_finish',
            ],
        },
        {   test_name      => 'the last package fails to compile',
            app_model_code => "package App::Model;\nuse strict;\nuse warnings;\n\$undeclared = 1;\n1;\n",
            expected_exit  => 255,
            expected_lines => [ 'on_runtime_postprocess_use App', 'on_runtime_postprocess_use Finisher' ],
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args           = Local::NamedArgs->new(%$case);
        my $test_name      = $args->get_r('test_name');
        my $app_model_code = $args->get_r('app_model_code');
        my $expected_exit  = $args->get_r('expected_exit');
        my $expected_lines = $args->get_r('expected_lines');

        $args->done;

        my $lib_dir = make_lib_dir( { %files, 'App/Model.pm' => $app_model_code } );
        my $result  = run_perlc( '--lib', $lib_dir, '--plugin' => 'Finisher' );

        is( $result->{exit}, $expected_exit, "$test_name: exits $expected_exit" ) or diag $result->{stderr};
        is( [ split /\n/, $result->{stdout} ],
            $expected_lines, "$test_name: calls on_runtime_finish only after the last package" );
    }
};
