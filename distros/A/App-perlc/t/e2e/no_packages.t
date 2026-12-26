#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::NamedArgs;
use Local::PerlcTest qw(
    run_perlc
    temp_dir
);

# Running perlc with no packages to compile check

subtest 'the compile check' => sub {
    my @cases = (
        {   test_name     => 'an empty lib directory',
            files         => {},
            expected_exit => 2,
        },
        {   test_name     => 'only a .pm file not named as a package',
            files         => { 'foo-bar.pm' => "1;\n" },
            expected_exit => 2,
        },
        {   test_name     => 'an empty lib directory with a .perlcrc',
            files         => { '.perlcrc' => '' },
            expected_exit => 0,
        },
        {   test_name     => '--ignore leaves nothing to check, without a .perlcrc',
            files         => { 'Foo.pm' => "package Foo;\n1;\n" },
            options       => [ '--ignore' => 'Foo' ],
            expected_exit => 0,
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args          = Local::NamedArgs->new(%$case);
        my $test_name     = $args->get_r('test_name');
        my $files         = $args->get_r('files');
        my $options       = $args->get_o( 'options', [] );
        my $expected_exit = $args->get_r('expected_exit');

        $args->done;

        my $lib_dir = temp_dir('lib');

        for my $file ( sort keys %$files ) {
            $lib_dir->child($file)->spew_utf8( $files->{$file} );
        }

        my $result = run_perlc( '--lib', $lib_dir, @$options );

        is( $result->{exit}, $expected_exit, "$test_name: exit status" ) or diag $result->{stderr};

        if ($expected_exit) {
            is( $result->{stderr},
                "The lib directory $lib_dir has no packages to check.\n"
                    . "If it is the right directory, run perlc config add --lib $lib_dir\n\n"
                    . "Run perlc --help for usage.\n",
                "$test_name: says why, and what to do"
              );
        } else {
            like( $result->{stderr}, qr/\A \S+ [ ] syntax [ ] OK \n \z/x, "$test_name: no notice" );
        }
    }
};

subtest 'perlc config add marks an empty lib directory as the right one' => sub {
    plan 3;

    my $lib_dir = temp_dir('lib');

    my $result = run_perlc( qw(config add), '--lib', $lib_dir );
    is( $result->{exit}, 0, 'perlc config add exits 0' ) or diag $result->{stderr};
    ok( $lib_dir->child('.perlcrc')->exists, 'creates the .perlcrc' );

    $result = run_perlc( '--lib', $lib_dir );
    is( $result->{exit}, 0, 'the compile check then passes' ) or diag $result->{stderr};
};
