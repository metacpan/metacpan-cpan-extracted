use strict;
use warnings;
use Test::More;
require './bin/http-api-core';
ok -f 'bin/http-api-core', 'CLI ships with the distribution';

local $ENV{HTTP_API_CORE_AUTHORIZATION} = 'Bearer private';
my @urls;
my @pages;
sub invoke {
    local @ARGV = ('get', 'https://example.test/search?q=abc', '--paginate', 'offset', @_);
    my ($out, $err) = ('', '');
    local *STDOUT;
    local *STDERR;
    open STDOUT, '>', \$out or die $!;
    open STDERR, '>', \$err or die $!;
    my $code = run(sub {
        my ($method, $url, $args) = @_;
        push @urls, "$method $url";
        my $body = shift @pages;
        return { status => defined($body) ? 200 : 403, headers => {},
                 content => defined($body) ? $body : 'private', reason => 'private' };
    });
    return [$code, $out, $err];
}

@pages = ('{"data":{"issues":[0,null]},"total":4}',
          '{"data":{"issues":[false,{"key":"A"}]},"total":4}');
is_deeply invoke(qw(--items data.issues --total total --limit 100
                    --offset-param startAt --limit-param maxResults)),
          [0, "0\nnull\nfalse\n{\"key\":\"A\"}\n", ''], 'JSON lines preserve false and null';
is_deeply \@urls, [map { "GET https://example.test/search?q=abc&maxResults=100&startAt=$_" } (0,2)],
          'preserves query and advances by returned count';
@pages = ('{"items":[1]}');
is_deeply invoke(), [0, "1\n", ''], 'short page without total';
@pages = ('{"items":[1],"total":5}');
is_deeply invoke(qw(--total total --max-pages 1)),
    [1, "1\n", "http-api-core: pagination maximum page count exceeded\n"], 'partial output on limit';
my $failure = invoke();
is $failure->[0], 1, 'HTTP failure';
is $failure->[1], '', 'no error on stdout';
unlike $failure->[2], qr/private/, 'no private content in diagnostics';
@pages = ('{"other":[]}');
is invoke()->[0], 1, 'missing item array';
is invoke('--limit', '0')->[0], 2, 'usage error';
done_testing;
