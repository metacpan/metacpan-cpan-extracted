use v5.36;
use lib 'src/lib';

use Test::More;

use Azure::SDK::Core::Page;
use Azure::SDK::Core::Pager;

subtest 'fetches pages lazily and traverses items' => sub {
    my @calls;
    my @pages = (
        Azure::SDK::Core::Page->new(
            items              => [qw(alpha beta)],
            continuation_token => 'page-2',
        ),
        Azure::SDK::Core::Page->new(items => ['gamma']),
    );
    my $pager = Azure::SDK::Core::Pager->new(
        fetch_page => sub ($continuation_token) {
            push @calls, $continuation_token;
            return shift @pages;
        },
    );

    is_deeply(\@calls, [], 'construction does not fetch a page');
    ok($pager->has_more, 'unstarted pager can fetch its first page');
    is($pager->next_item, 'alpha', 'first item fetched lazily');
    is_deeply(\@calls, [undef], 'first page requested without a token');
    is($pager->next_item, 'beta', 'remaining item uses current page');
    is(scalar @calls, 1, 'current page does not trigger another request');
    is($pager->next_item, 'gamma', 'item traversal follows continuation token');
    is_deeply(\@calls, [undef, 'page-2'], 'next page receives opaque token');
    is($pager->next_item, undef, 'exhausted item traversal returns undef');
    ok(!$pager->has_more, 'last page exhausts pager');
    is($pager->next_page, undef, 'exhausted page traversal returns undef');
    is(scalar @calls, 2, 'exhausted pager sends no request');
};

subtest 'resumes page traversal from a continuation token' => sub {
    my @calls;
    my $pager = Azure::SDK::Core::Pager->new(
        continuation_token => 'saved-token',
        fetch_page => sub ($continuation_token) {
            push @calls, $continuation_token;
            return Azure::SDK::Core::Page->new(items => ['resumed']);
        },
    );

    is($pager->continuation_token, 'saved-token', 'saved token exposed before fetch');
    my $page = $pager->next_page;
    is_deeply(\@calls, ['saved-token'], 'saved token starts resumed request');
    is_deeply($page->items, ['resumed'], 'resumed page returned');
    is_deeply($pager->items, ['resumed'], 'current page items exposed');
};

subtest 'rejects a repeated continuation token' => sub {
    my $calls = 0;
    my $pager = Azure::SDK::Core::Pager->new(
        fetch_page => sub ($continuation_token) {
            $calls++;
            return Azure::SDK::Core::Page->new(
                continuation_token => 'same-token',
            );
        },
    );

    $pager->next_page;
    eval { $pager->next_page; };

    like($@, qr/repeated continuation token/, 'continuation cycle fails clearly');
    is($calls, 2, 'cycle stops after the repeated response');
    ok(!$pager->has_more, 'failed cycle cannot issue another request');
};

done_testing();