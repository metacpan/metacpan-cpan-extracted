#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 2;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

# Commands run from the lib dir, in sh or cmd.exe: perl by its full path,
# quoted, then a script beside the modules, in a form both shells read alike
my $PERL = qq{"$^X"};

subtest '--setup-eval-cmd evals the printed code before any package is used' => sub {
    my @cases = (
        {   test_name => 'code setting %ENV',
            cmds      => ["$PERL env_on.pl"],
        },
        {   test_name => 'code without strict, in package main, as a file run with do',
            cmds      => ["$PERL no_strict.pl"],
        },
        {   test_name => 'each command in order',
            cmds      => [ "$PERL value_on.pl", "$PERL env_from_value.pl" ],
        },
        {   test_name => 'code that returns early',
            cmds      => ["$PERL returns_early.pl"],
        },
        {   test_name => 'a command that prints nothing',
            cmds      => [ "$PERL env_on.pl", "$PERL prints_nothing.pl" ],
        },
        {   test_name      => 'a failing command',
            cmds           => ["$PERL exit_3.pl"],
            expected_error => "--setup-eval-cmd $PERL exit_3.pl exited with status 3",
        },
        {   test_name      => 'code that dies',
            cmds           => ["$PERL dies.pl"],
            expected_error =>
                "--setup-eval-cmd $PERL dies.pl printed code that failed: no setup at setup-eval-cmd output line 1.",
        },
        {   test_name      => 'code with a syntax error',
            cmds           => ["$PERL syntax_error.pl"],
            expected_error =>
                "--setup-eval-cmd $PERL syntax_error.pl printed code that failed: Unmatched right curly bracket at setup-eval-cmd output line 1, at end of line",
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir(
        {   'NeedsEnv.pm' => <<'END_OF_PM',
package NeedsEnv;
use strict;
use warnings;
BEGIN { die "PERLC_TEST_ENV is not set\n" if ( $ENV{PERLC_TEST_ENV} || '' ) ne 'on' }
1;
END_OF_PM
            'env_on.pl'         => q{print q{$ENV{PERLC_TEST_ENV} = "on";};},
            'no_strict.pl'      => q{print q{$Value = "on"; $ENV{PERLC_TEST_ENV} = $main::Value;};},
            'value_on.pl'       => q{print q{$Value = "on";};},
            'env_from_value.pl' => q{print q{$ENV{PERLC_TEST_ENV} = $Value;};},
            'returns_early.pl'  => q{print q{$ENV{PERLC_TEST_ENV} = "on"; return; die "not reached";};},
            'prints_nothing.pl' => q{exit 0;},
            'exit_3.pl'         => q{print q{$ENV{PERLC_TEST_ENV} = "on";}; exit 3;},
            'dies.pl'           => q{print q{die "no setup"};},
            'syntax_error.pl'   => q[print '}';],
        }
    );

    local %ENV = %ENV;
    delete $ENV{PERLC_TEST_ENV};

    for my $case (@cases) {
        my $args           = Local::NamedArgs->new(%$case);
        my $test_name      = $args->get_r('test_name');
        my $cmds           = $args->get_r('cmds');
        my $expected_error = $args->get_o('expected_error');

        $args->done;

        my $result = run_perlc( '--lib', $lib_dir, map { ( '--setup-eval-cmd', $_ ) } @$cmds );

        if ( defined $expected_error ) {
            isnt( $result->{exit}, 0, "$test_name: fails" );
            like( $result->{stderr}, qr/^\Q$expected_error\E\n/m, "$test_name: says why" );
        } else {
            is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};
            like( $result->{stderr}, qr/syntax OK/, "$test_name: perl -c reports syntax OK" );
        }
    }
};

subtest '--setup-eval-cmd output stays out of the generated script' => sub {
    plan 3;

    my $lib_dir = make_lib_dir(
        {   'NeedsEnv.pm' => <<'END_OF_PM',
package NeedsEnv;
use strict;
use warnings;
BEGIN { die "PERLC_TEST_ENV is not set\n" if ( $ENV{PERLC_TEST_ENV} || '' ) ne 'xxxy' }
1;
END_OF_PM

            # Prints a value its own text doesn't hold
            'print_env.pl' => q{print q{$ENV{PERLC_TEST_ENV} = "}, "x" x 3, q{y";};},
        }
    );

    my @cmd_option = ( '--setup-eval-cmd', "$PERL print_env.pl" );

    local %ENV = %ENV;
    delete $ENV{PERLC_TEST_ENV};

    my $result = run_perlc( '--lib', $lib_dir, @cmd_option );
    is( $result->{exit}, 0, 'applies the output' ) or diag $result->{stderr};

    $result = run_perlc( '--lib', $lib_dir, @cmd_option, '--script-only', '--script-id', "e2e_setup_eval_$$" );
    is( $result->{exit}, 0, 'builds the script' ) or diag $result->{stderr};

    chomp( my $script_path = $result->{stdout} );
    my $script = path($script_path);

    unlike( $script->slurp_utf8, qr/xxxy/, 'without the output' );

    $script->remove;
};
