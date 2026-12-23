#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 3;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Util qw(
    all
    any
);

use Local::NamedArgs;

subtest 'all and any of a list' => sub {
    my @cases = (
        {   test_name    => 'no items',
            items        => [],
            expected_all => 1,
            expected_any => 0,
        },
        {   test_name    => 'every item matches',
            items        => [ 2, 4 ],
            expected_all => 1,
            expected_any => 1,
        },
        {   test_name    => 'only the first matches',
            items        => [ 2, 3 ],
            expected_all => 0,
            expected_any => 1,
        },
        {   test_name    => 'only the last matches',
            items        => [ 3, 2 ],
            expected_all => 0,
            expected_any => 1,
        },
        {   test_name    => 'none matches',
            items        => [ 1, 3 ],
            expected_all => 0,
            expected_any => 0,
        },
        # Its own truth isn't the result
        {   test_name    => 'a false item matches',
            items        => [0],
            expected_all => 1,
            expected_any => 1,
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args         = Local::NamedArgs->new(%$case);
        my $test_name    = $args->get_r('test_name');
        my $items        = $args->get_r('items');
        my $expected_all = $args->get_r('expected_all');
        my $expected_any = $args->get_r('expected_any');

        $args->done;

        # Assigned, so in scalar context
        my $is_all_even = all { $_ % 2 == 0 } @$items;
        my $is_any_even = any { $_ % 2 == 0 } @$items;

        is( $is_all_even, $expected_all, "$test_name: all" );
        is( $is_any_even, $expected_any, "$test_name: any" );
    }
};

subtest 'items are visited in order, up to the one that decides' => sub {
    plan 2;

    my @visited_by_all;
    my @visited_by_any;

    all { push @visited_by_all, $_; $_ < 2 } 1 .. 4;
    any { push @visited_by_any, $_; $_ > 2 } 1 .. 4;

    is( \@visited_by_all, [ 1, 2 ], 'all stops at the first that does not match' );
    is( \@visited_by_any, [ 1, 2, 3 ], 'any stops at the first that matches' );
};

subtest 'the caller\'s $_ is left as it was' => sub {
    plan 2;

    for ('outer') {
        my $is_all_long = all { length > 1 } qw(ab cd);
        is( $_, 'outer', 'after all' );

        my $is_any_long = any { length > 1 } qw(ab cd);
        is( $_, 'outer', 'after any' );
    }
};
