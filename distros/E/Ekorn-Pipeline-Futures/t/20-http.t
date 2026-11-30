use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# Skips without what callers bring, as the distribution needs only Future.
BEGIN {
    for my $module (qw(
        Future::AsyncAwait IO::Async::Loop Net::Async::HTTP
        Net::Async::HTTP::Server))
    {
        eval "require $module; 1" or skip_all("needs $module");
    }
}

# Real HTTP, to a server on the same loop, in this process, so that it
# runs as it is on Windows, which has no fork of its own.

use Future::AsyncAwait;
use HTTP::Response;
use IO::Async::Loop;
use Net::Async::HTTP;
use Net::Async::HTTP::Server;
use Time::HiRes qw(time);

use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(:flow);
use Ekorn::Pipeline::Futures qw(in_futures in_futures_as_ready);

my $loop     = IO::Async::Loop->new;
my $answered = 0;
my %connections;    # the connections requests came on, by address


# Answers /page/N?ms=M with "page N", after M milliseconds.
sub answer ($server, $request) {
    $connections{0+ $request->{conn}} = 1;    # the server's own, but only a test reads it
    my($n)  = $request->path                 =~ m( /page/ (\d+) )x;
    my($ms) = ($request->query_string // '') =~ m( ms = (\d+) )x;
    $loop->delay_future(after => ($ms // 0) / 1000)->on_done(sub {
        my $response = HTTP::Response->new(200);
        $response->content_type('text/plain');
        $response->content("page $n");
        $response->content_length(length $response->content);
        $request->respond($response);
        $answered++;
    })->retain;
    return;
}

my $server = Net::Async::HTTP::Server->new(on_request => \&answer);
$loop->add($server);
$server->listen(
    addr =>
        {family => 'inet', socktype => 'stream', ip => '127.0.0.1', port => 0},
    queuesize => 128,
)->get;
my $base = sprintf 'http://127.0.0.1:%d', $server->read_handle->sockport;


sub client (%options) {
    my $http = Net::Async::HTTP->new(%options);
    $loop->add($http);
    return $http;
}


sub fetch ($http) {
    return async sub ($url) {
        my $response = await $http->GET($url);
        return $response->content;
    };
}


subtest 'pages, fetched at once, given in order' => sub {
    my $http  = client(max_connections_per_host => 0);
    my @urls  = map { "$base/page/$_?ms=100" } 1 .. 40;
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_futures(20, fetch($http)))->(@urls);
    my $took  = time - $start;
    is \@got, [map { "page $_" } 1 .. 40], 'every page, in order';
    ok $took < 1.5, sprintf 'took %.2fs, against 4s one at a time', $took;
    $loop->remove($http);
};

subtest "Net::Async::HTTP's default: one connection to a host" => sub {
    my @urls = map { "$base/page/$_?ms=100" } 1 .. 10;
    my %ways = (
        default   => [],
        unlimited => [max_connections_per_host => 0],
        apart     => [max_connections_per_host => 0, pipeline => 0],
    );
    my %used;
    for my $way (sort keys %ways) {
        my $http = client(@{ $ways{$way} });
        %connections = ();
        Ekorn::Pipeline->new(in_futures(10, fetch($http)))->(@urls);
        $used{$way} = keys %connections;
        $loop->remove($http);
    }
    is $used{default}, 1,
        'by default, ten requests on one connection, pipelined';
    ok $used{unlimited} > 1,
        "unlimited, $used{unlimited} connections, still pipelined";
    ok $used{apart} > 1,
        "unlimited and not pipelined, $used{apart} connections";
};

subtest 'unordered, and cut short' => sub {
    my $http = client(max_connections_per_host => 0);
    my @urls = map { "$base/page/$_?ms=" . ($_ == 1 ? 400 : 20) } 1 .. 10;
    my @got
        = Ekorn::Pipeline->new(in_futures_as_ready(10, fetch($http)))->(@urls);
    is $got[-1],    'page 1',                         'the slow page last';
    is [sort @got], [sort map { "page $_" } 1 .. 10], 'every page';

    $answered = 0;
    my @slow  = map { "$base/page/$_?ms=300" } 1 .. 10;
    my $start = time;
    @got = Ekorn::Pipeline->new(in_futures_as_ready(10, fetch($http)), take(1))
        ->(@urls[1 .. 9], @slow);
    my $took = time - $start;
    is scalar @got, 1, 'one page';
    ok $took < 0.25, sprintf 'took %.2fs: not waiting for the rest', $took;
    $loop->remove($http);
};

done_testing;
