#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

my $SORT_SHUFFLE = 'App::perlc::Plugin::SortShuffle';

# Lib dir: packages that each compile on their own
my $lib_dir = make_lib_dir( { map { ( "$_.pm" => "package $_;\n1;\n" ) } qw(Alpha Bravo Charlie Delta Echo Foxtrot) } );

subtest 'the printed seed repeats the order' => sub {
    plan 6;

    my $picked = run_perlc( '--lib', $lib_dir, '--verbose', '--plugin', $SORT_SHUFFLE );

    my ($picked_seed) = $picked->{stdout} =~ /\A SortShuffle [ ] seed [ ] (\d+) [.] /x;
    $picked_seed //= 0;

    my $expected_seed_line = "SortShuffle seed $picked_seed.  Repeat this order with --plugin $SORT_SHUFFLE=$picked_seed";

    is( $picked->{exit}, 0, 'no seed: passes' );
    like( $picked->{stdout}, qr/\A \Q$expected_seed_line\E \n \n/x, 'no seed: prints the seed it picked first on STDOUT' );
    unlike( $picked->{stderr}, qr/SortShuffle seed/, 'no seed: prints no seed on STDERR' );

    my $repeated = run_perlc( '--lib', $lib_dir, '--verbose', '--plugin', "$SORT_SHUFFLE=$picked_seed" );

    ( my $picked_packages = $picked->{stdout} ) =~ s/\A \Q$expected_seed_line\E \n \n//x;

    is( $repeated->{exit},   0,                'the seed given: passes' );
    is( $repeated->{stdout}, $picked_packages, 'the seed given: checks the packages in the same order, and prints no seed' );
    unlike( $repeated->{stderr}, qr/SortShuffle seed/, 'the seed given: prints no seed on STDERR' );
};

subtest 'a seed perlc can not use' => sub {
    my @cases = (
        {   test_name => 'not a number',
            seed      => 'abc',
        },
        {   test_name => 'negative',
            seed      => '-1',
        },
        {   test_name => 'not whole',
            seed      => '1.5',
        },
        {   test_name => 'past the largest seed srand tells apart',
            seed      => '4294967296',
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name = delete $case->{test_name} // confess 'test_name is required';
        my $seed      = delete $case->{seed}      // confess 'seed is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib_dir, '--plugin', "$SORT_SHUFFLE=$seed" );

        my ($first_stderr_line) = split /\n/x, $result->{stderr};

        isnt( $result->{exit}, 0, "$test_name: fails" );
        is( $first_stderr_line,
            "--plugin $SORT_SHUFFLE=$seed: the seed must be a whole number from 0 to 4294967295",
            "$test_name: says why"
          );
    }
};
