#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 4;

use Carp qw(confess);
use FindBin qw($Bin);
use Path::Tiny qw(path);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    run_perlc_in
);

# Lib dir: one package, so --verbose prints one line after the path
my $lib_dir      = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );
my $lib_dir_name = $lib_dir->realpath->stringify;

subtest 'prints the full path of the lib directory first, then checks it' => sub {
    my @cases = (
        {   test_name => 'a relative --lib',
            run_in    => $lib_dir->parent,
            args      => [ '--lib', $lib_dir->basename ],
        },
        {   test_name => 'found from the cwd',
            run_in    => $lib_dir,
            args      => [],
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name = delete $case->{test_name} // confess 'test_name is required';
        my $run_in    = delete $case->{run_in}    // confess 'run_in is required';
        my $args      = delete $case->{args}      // confess 'args is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc_in( $run_in, @$args, '--lib-print', '--verbose' );

        is( $result->{exit},   0,                          "$test_name: passes" ) or diag $result->{stderr};
        is( $result->{stdout}, "$lib_dir_name\n    Foo\n", "$test_name: the path, then the packages checked" );
    }
};

subtest 'saved in the .perlcrc' => sub {
    plan 5;

    my $saved_lib_dir = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );

    my $result = run_perlc( qw(config add --lib), $saved_lib_dir, '--lib-print' );
    is( $result->{exit}, 0, 'perlc config add --lib-print exits 0' ) or diag $result->{stderr};

    $result = run_perlc( '--lib', $saved_lib_dir );
    is( $result->{exit},   0,                                          'saved: passes' ) or diag $result->{stderr};
    is( $result->{stdout}, $saved_lib_dir->realpath->stringify . "\n", 'saved: prints the path' );

    $result = run_perlc( '--lib', $saved_lib_dir, '--no-lib-print' );
    is( $result->{exit},   0,  '--no-lib-print: passes' ) or diag $result->{stderr};
    is( $result->{stdout}, '', '--no-lib-print: prints nothing' );
};

subtest 'with --script-only' => sub {
    plan 4;

    my $result = run_perlc( '--lib', $lib_dir, '--lib-print', '--script-only' );

    my @stdout_lines = split /\n/x, $result->{stdout};
    my $script_name  = $stdout_lines[1] // '';

    is( $result->{exit},      0,             'passes' ) or diag $result->{stderr};
    is( scalar @stdout_lines, 2,             'prints two lines' );
    is( $stdout_lines[0],     $lib_dir_name, 'the path of the lib directory first' );
    ok( path($script_name)->is_file, 'then the path of the generated script' );
};

subtest 'perlc fails before finding the lib directory' => sub {
    plan 2;

    my $result = run_perlc( '--lib', $lib_dir->child('missing'), '--lib-print' );

    is( $result->{exit},   2,  'exits 2' );
    is( $result->{stdout}, '', 'prints nothing to STDOUT' );
};
