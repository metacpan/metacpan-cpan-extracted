#!/usr/bin/env perl

use v5.38;
use lib ('../lib', 'lib');
use Test2::V0 '!call';

use Logic::Relational::Syntax;

logic AnalyticsKB {
    description 'Product and Sales Analytics Test KB';

    facts {
        product('Chai',       'Beverages', 18);
        product('Chang',      'Beverages', 18);
        product('Ipoh',       'Beverages', 46);
        product('Ikura',      'Seafood',   31);
        product('Tigers',     'Seafood',   62.5);
        product('Konbu',      'Seafood',   6);
        product('Gorgonzola', 'Dairy',     12.5);
        product('Queso',      'Dairy',     21);
    }
};

subtest 'order_by numeric, lexical, multi-key, unselected sort key, and offset pagination' => sub {
    my $top3 = AnalyticsKB->query_data(
        {
            goals    => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            select   => ['$name', '$price'],
            order_by => [{ var => '$price', dir => 'desc' }],
            limit    => 3,
        }
    );

    ok($top3->{ok}, 'Top 3 by price desc succeeded');
    is($top3->{count}, 3, 'Returned 3 rows');
    ok($top3->{truncated}, 'truncated is true when more rows exist');
    is(
        $top3->{results},
        [
            { name => 'Tigers', price => 62.5 },
            { name => 'Ipoh',   price => 46 },
            { name => 'Ikura',  price => 31 },
        ],
        'Sorted numerically descending (62.5 > 46 > 31, not lexical string order)'
    );

    # Page 2 via offset
    my $page2 = AnalyticsKB->query_data(
        {
            goals    => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            select   => ['$name'],
            order_by => [{ var => '$price', dir => 'desc' }, { var => '$name', dir => 'asc' }],
            offset   => 3,
            limit    => 3,
        }
    );
    ok($page2->{ok}, 'Offset pagination with multi-key sort and unselected sort key succeeded');
    is(
        $page2->{results},
        [{ name => 'Queso' }, { name => 'Chai' }, { name => 'Chang' },],
        'Page 2 breaks 18/18 tie alphabetically (Chai before Chang) and projects only name'
    );

    # Streaming offset (without order_by/aggregates)
    my $stream_off = AnalyticsKB->query_data(
        {
            goals  => [{ pred => 'product', args => ['$name', 'Seafood', '$_'] }],
            select => ['$name'],
            offset => 1,
            limit  => 2,
        }
    );
    ok($stream_off->{ok}, 'Streaming offset succeeded');
    is($stream_off->{count}, 2, 'Streaming offset skipped 1st Seafood item and returned 2');
};

subtest 'Global aggregation (count, count_distinct, sum, min, max, avg) and empty set' => sub {
    my $res = AnalyticsKB->query_data(
        {
            goals      => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            aggregates => [
                { fn => 'count',          as  => 'total_products' },
                { fn => 'count_distinct', var => '$cat',   as => 'category_count' },
                { fn => 'count_distinct', var => '$price', as => 'distinct_prices' },
                { fn => 'sum',            var => '$price', as => 'total_price' },
                { fn => 'min',            var => '$price', as => 'min_price' },
                { fn => 'max',            var => '$price', as => 'max_price' },
                { fn => 'avg',            var => '$price', as => 'avg_price' },
            ],
        }
    );

    ok($res->{ok}, 'Global aggregation succeeded');
    is($res->{count}, 1, 'Global aggregation returns 1 summary row');
    my $row = $res->{results}[0];
    is($row->{total_products},  8,      'Counted all 8 products');
    is($row->{category_count},  3,      '3 distinct categories');
    is($row->{distinct_prices}, 7,      '7 distinct prices (Chai and Chang share 18)');
    is($row->{total_price},     215,    'Sum preserves both 18-priced beverages (215)');
    is($row->{min_price},       6,      'Min price is 6');
    is($row->{max_price},       62.5,   'Max price is 62.5');
    is($row->{avg_price},       26.875, 'Avg price is 26.875');

    # Global aggregation over 0 matching rows
    my $empty = AnalyticsKB->query_data(
        {
            goals      => [{ pred => 'product', args => ['$name', 'Nonexistent', '$price'] }],
            aggregates =>
                [{ fn => 'count', as => 'cnt' }, { fn => 'sum', var => '$price', as => 'total' },],
        }
    );
    ok($empty->{ok}, 'Global aggregation on 0 rows succeeded');
    is($empty->{results}, [{ cnt => 0, total => undef }], 'Empty global count=0, sum=undef');
};

subtest 'Grouped aggregation with order_by on aggregate alias' => sub {
    my $res = AnalyticsKB->query_data(
        {
            goals      => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            group_by   => ['$cat'],
            aggregates => [
                { fn => 'count', var => '$name',  as => 'cnt' },
                { fn => 'sum',   var => '$price', as => 'cat_sum' },
                { fn => 'max',   var => '$price', as => 'top_price' },
            ],
            order_by => [{ var => 'cat_sum', dir => 'desc' }],
        }
    );

    ok($res->{ok}, 'Grouped aggregation succeeded');
    is(
        $res->{results},
        [
            { cat => 'Seafood',   cnt => 3, cat_sum => 99.5, top_price => 62.5 },
            { cat => 'Beverages', cnt => 3, cat_sum => 82,   top_price => 46 },
            { cat => 'Dairy',     cnt => 2, cat_sum => 33.5, top_price => 21 },
        ],
        'Grouped counts, sums (keeping both 18-priced beverages!), and max sorted by cat_sum desc'
    );

    # Empty grouped query returns 0 rows
    my $empty_grp = AnalyticsKB->query_data(
        {
            goals      => [{ pred => 'product', args => ['$name', 'Nonexistent', '$price'] }],
            group_by   => ['$name'],
            aggregates => [{ fn => 'count', as => 'cnt' }],
        }
    );
    ok($empty_grp->{ok}, 'Empty grouped query succeeded');
    is($empty_grp->{count}, 0, 'Empty grouped query yields 0 rows');
};

subtest 'max_scan_rows guardrail, validation errors, and undef unification warning-free' => sub {
    my $scan_err = AnalyticsKB->query_data(
        {
            goals         => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            order_by      => [{ var  => '$price',  dir  => 'desc' }],
            max_scan_rows => 3,
        }
    );
    is($scan_err->{ok},         0,                   'Exceeding max_scan_rows fails cleanly');
    is($scan_err->{error_code}, 'MAX_SCAN_EXCEEDED', 'Returned MAX_SCAN_EXCEEDED');

    my $bad_fn = AnalyticsKB->query_data(
        {
            goals      => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            aggregates => [{ fn   => 'median',  var  => '$price', as => 'm' }],
        }
    );
    is($bad_fn->{ok},         0,              'Unsupported aggregate fn rejected');
    is($bad_fn->{error_code}, 'INVALID_SPEC', 'INVALID_SPEC for unsupported fn');

    my $bad_order = AnalyticsKB->query_data(
        {
            goals    => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            order_by => [{ var  => '$price',  dir  => 'sideways' }],
        }
    );
    is($bad_order->{ok},         0,              'Invalid order_by dir rejected');
    is($bad_order->{error_code}, 'INVALID_SPEC', 'INVALID_SPEC for bad dir');

    my $bad_offset = AnalyticsKB->query_data(
        {
            goals  => [{ pred => 'product', args => ['$name', '$cat', '$price'] }],
            offset => -1,
        }
    );
    is($bad_offset->{ok}, 0, 'Negative offset rejected');

    # IMP-09: undef unification must not emit Perl uninitialized warnings
    my @warns;
    local $SIG{__WARN__} = sub ($w) {push @warns, $w;};
    my $undef_res = AnalyticsKB->query_data(
        {
            goals  => [{ pred => 'product', args => ['$name', undef, '$_'] }],
            select => ['$name'],
        }
    );
    ok($undef_res->{ok}, 'Undef argument query succeeded');
    is($undef_res->{count}, 0,  'Undef argument matched 0 non-null facts');
    is(\@warns,             [], 'No uninitialized warnings emitted by Unifier::unify on undef');
};

done_testing;
