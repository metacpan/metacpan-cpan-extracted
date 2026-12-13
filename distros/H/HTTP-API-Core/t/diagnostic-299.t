use strict;
use warnings;
use Test::More;
use HTTP::API::Core;

my $api = HTTP::API::Core->new(
    base_url => 'https://example.invalid',
    retry => { attempts => 2, base_delay => 0, max_delay => 0 },
    transport => sub {
        return { status => 500, reason => 'Internal Server Error',
            headers => { 'content-type' => 'text/plain' },
            content => "secret-body\nmore" };
    },
);
eval { $api->get('/search', query => { token => 'secret-query' }) };
my $error = $@;
isa_ok($error, 'HTTP::API::Core::Error');
is($error->attempts, 2, 'attempt count');
is(scalar @{ $error->retry_history }, 2, 'history count');
unlike($error->diagnostic, qr/secret/, 'safe default');
like($error->diagnostic(include_url => 1), qr/secret-query/, 'URL opt-in');
like($error->diagnostic(include_body => 1, max_body => 6), qr/body=secret \[truncated\]/, 'bounded body');
my $history = $error->retry_history;
$history->[0]{summary} = 'changed';
unlike($error->diagnostic, qr/changed/, 'defensive history copy');
my $pager = $api->paginate('/search', mode => 'offset', start_offset => 50,
    page_size => 10, items => 'issues', total => 'total');
eval { $pager->next };
my $page_error = $@;
is($page_error->pagination_context->{offset}, 50, 'failed offset');
like($page_error->diagnostic, qr/pagination_page_size=10/, 'page size diagnostic');
like($page_error->diagnostic, qr/elapsed=/, 'attempt timing');
done_testing;
