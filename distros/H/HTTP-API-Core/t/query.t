use strict;
use warnings;
use Test::More;
use utf8;

use HTTP::API::Core;
use HTTP::API::Core::Auth qw(api_key_auth);

my @seen;
my $api = HTTP::API::Core->new(
    base_url => 'https://api.example.test',
    transport => sub {
        my ($method, $url, $opts) = @_;
        push @seen, $url;
        return { status => 200, reason => 'OK', headers => {}, content => '{}' };
    },
);

$api->get('/users', query => { q => 'hello world', page => 2 });
is $seen[-1], 'https://api.example.test/users?page=2&q=hello%20world', 'scalar query values encoded deterministically';

$api->get('/users', query => { tag => ['admin', 'staff'], skip => undef });
is $seen[-1], 'https://api.example.test/users?tag=admin&tag=staff', 'arrays repeat keys and undef is omitted';

$api->get('/users?sort=name', query => { page => 3 });
is $seen[-1], 'https://api.example.test/users?sort=name&page=3', 'existing query string preserved';

$api->get('/users#section', query => { q => 'x' });
is $seen[-1], 'https://api.example.test/users?q=x#section', 'query inserted before fragment';

$api->get('https://other.example.test/items?x=1#frag', query => { y => 'a/b' });
is $seen[-1], 'https://other.example.test/items?x=1&y=a%2Fb#frag', 'absolute URL supports query and fragment';

$api->get('/unicode', query => { q => '東京' });
is $seen[-1], 'https://api.example.test/unicode?q=%E6%9D%B1%E4%BA%AC', 'UTF-8 encoded as percent bytes';

$api->get('/empty', query => {});
is $seen[-1], 'https://api.example.test/empty', 'empty query leaves URL unchanged';

my $header_error;
eval { $api->get('/bad-headers', headers => []) };
$header_error = $@;
like $header_error, qr/headers must be a hash reference/, 'request headers must be hashref';

eval { $api->get('/bad-header-value', headers => { 'X-Test' => [] }) };
$header_error = $@;
like $header_error, qr/header values must be scalars or undef/, 'request header reference values are rejected';

my $error;
eval { $api->get('/bad', query => []) };
$error = $@;
like $error, qr/query must be a hash reference/, 'query must be hashref';

eval { $api->get('/bad', query => { nested => { x => 1 } }) };
$error = $@;
like $error, qr/query values must be scalars/, 'nested query values rejected';

eval { $api->get('/bad', query => { tag => ['ok', {}] }) };
$error = $@;
like $error, qr/query parameter array values must contain only scalars or undef/,
    'nested references inside request query arrays are rejected';

my $hook_url;
my $hook_api = HTTP::API::Core->new(
    base_url => 'https://api.example.test',
    hooks => { before_request => sub { $hook_url = $_[0]{url} } },
    transport => sub { return { status => 200, reason => 'OK', headers => {}, content => '{}' } },
);
$hook_api->get('/hook', query => { q => 'a b' });
is $hook_url, 'https://api.example.test/hook?q=a%20b', 'before_request sees encoded URL';

# Exercise the same URL through a direct call and through a paginator.
# The auth hook recognizes an existing key by its decoded name. Ordinary
# query parameters, including duplicates of existing ones, are appended.
{
    my @urls;
    my $client = HTTP::API::Core->new(
        base_url => 'https://api.example.test',
        hooks => {
            before_request => api_key_auth(
                in => 'query', name => 'api/key', value => 'a +b',
            ),
        },
        transport => sub {
            push @urls, $_[1];
            return { status => 200, content => '{"items":[1]}' };
        },
    );
    my $path = '/search?tag=first&api%2fkey=explicit#frag?tag=ignored';
    my $query = {
        tag => ['a b', undef, '0', '', '+/%~'],
        skip => [undef], '名' => '東京',
    };
    my $expected = 'https://api.example.test/search?tag=first&api%2fkey=explicit'
        . '&tag=a%20b&tag=0&tag=&tag=%2B%2F%25~&%E5%90%8D=%E6%9D%B1%E4%BA%AC'
        . '#frag?tag=ignored';
    $client->get($path, query => $query);
    is_deeply scalar($client->paginate($path, query => $query)->all), [1],
        'paginated request with encoded parameters succeeds';
    is_deeply \@urls, [$expected, $expected],
        'both request paths preserve duplicates, UTF-8, escapes, credentials and fragments';

    $client->paginate('/search#frag?x=1',
        query => { tag => 'start' }, request => { query => { tag => 'later' } },
    )->all;
    is $urls[-1], 'https://api.example.test/search?tag=start&tag=later&api%2Fkey=a%20%2Bb#frag?x=1',
        'pagination and request parameters precede the auth key and fragment';
}

done_testing;
