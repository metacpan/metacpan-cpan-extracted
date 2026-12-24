#!perl
# The headers on the outer request and response.
use strict;
use warnings;
use Test::More;
use HTTP::Request;
use HTTP::Response;
use HTTP::Request::Multi;

my %reqs = (1 => HTTP::Request->new(GET => "http://example.com/1"));

my $req = HTTP::Request::Multi->create_request("http://example.com:8080/multi", \%reqs);
like($req->header('Content-Type'), qr{\Amultipart/parallel; boundary="[^"\n]+"\z}, "request Content-Type has a boundary and no trailing newline");
is($req->protocol, 'HTTP/1.1', "request is HTTP/1.1");
is($req->header('Host'), 'example.com:8080', "Host header includes a non-default port");
is($req->header('Content-Length'), length($req->content), "request has a Content-Length");

$req = HTTP::Request::Multi->create_request("http://example.com/multi", ['X-Foo' => 'bar'], \%reqs);
is($req->header('X-Foo'), 'bar', "extra request headers are kept");
is($req->header('Host'), 'example.com', "Host header has no port when it's the default");

$req = HTTP::Request::Multi->create_request("/multi", \%reqs);
ok(!defined $req->header('Host'), "no Host header for a relative URL");

eval { HTTP::Request::Multi->create_request(undef, \%reqs) };
like($@, qr/You must pass in a URL/, "create_request needs a URL");

my $res = HTTP::Request::Multi->create_response({ 1 => HTTP::Response->new(200, "OK") });
like($res->header('Content-Type'), qr{\Amultipart/parallel; boundary="[^"\n]+"\z}, "response Content-Type has a boundary and no trailing newline");
is($res->code, 207, "response is 207");
is($res->protocol, 'HTTP/1.1', "response is HTTP/1.1");
is($res->header('Content-Length'), length($res->content), "response has a Content-Length");

$res = HTTP::Request::Multi->create_response(['X-Foo' => 'bar'], { 1 => HTTP::Response->new(200, "OK") });
is($res->header('X-Foo'), 'bar', "extra response headers are kept");

done_testing;
