#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 1;

use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

subtest '--setup-do runs each file before any package is used' => sub {
    # As perl names it: the absolute path perlc gives it, by the platform's rules
    my $dies_file = File::Spec->catfile(qw(setup dies.pl));

    my @cases = (
        {   test_name => 'a file setting %ENV',
            files     => ['setup/env.pl'],
        },
        {   test_name => 'a relative path from the lib dir, whatever the cwd',
            files     => ['../outside/env.pl'],
        },
        {   test_name => 'each file in order',
            files     => [ 'setup/value.pl', 'setup/env_from_value.pl' ],
        },
        {   test_name      => 'a file that cannot be read',
            files          => ['setup/missing.pl'],
            expected_error => qr/^--setup-do setup\/missing\.pl is not a readable file\n/m,
        },
        {   test_name      => 'a directory',
            files          => [ 'setup', 'setup/env.pl' ],
            expected_error => qr/^--setup-do setup is not a readable file\n/m,
        },
        {   test_name      => 'code that dies',
            files          => ['setup/dies.pl'],
            expected_error => qr/^--setup-do setup\/dies\.pl failed: no setup at \S+\Q$dies_file\E line 1\.\n/m,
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
            'setup/env.pl'            => q{$ENV{PERLC_TEST_ENV} = "on";},
            'setup/value.pl'          => q{$Value = "on";},
            'setup/env_from_value.pl' => q{$ENV{PERLC_TEST_ENV} = $Value;},
            'setup/dies.pl'           => q{die "no setup"},
        }
    );
    my $outside_file = $lib_dir->sibling('outside')->child('env.pl');
    $outside_file->touchpath->spew_utf8(q{$ENV{PERLC_TEST_ENV} = "on";});

    local %ENV = %ENV;
    delete $ENV{PERLC_TEST_ENV};

    for my $case (@cases) {
        my $args           = Local::NamedArgs->new(%$case);
        my $test_name      = $args->get_r('test_name');
        my $files          = $args->get_r('files');
        my $expected_error = $args->get_o('expected_error');

        $args->done;

        my $result = run_perlc( '--lib', $lib_dir, map { ( '--setup-do', $_ ) } @$files );

        if ( defined $expected_error ) {
            isnt( $result->{exit}, 0, "$test_name: fails" );
            like( $result->{stderr}, $expected_error, "$test_name: says why" );
        } else {
            is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};
            like( $result->{stderr}, qr/syntax OK/, "$test_name: perl -c reports syntax OK" );
        }
    }
};
