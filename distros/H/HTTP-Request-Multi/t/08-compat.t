#!perl
# Version 0.5 used message/http-request and message/http-response for
# the parts rather than application/http-request and
# application/http-response. Those messages should still parse.
use strict;
use warnings;
use Test::More;
use HTTP::Request;
use HTTP::Response;
use HTTP::Request::Multi;

my %reqs = (1 => HTTP::Request->new(GET  => "http://example.com/1", ['Accept' => 'text/html']),
            2 => HTTP::Request->new(POST => "http://example.com/2", ['Content-Type' => 'text/plain'], "Testing\n"));
my $req  = HTTP::Request::Multi->create_request("http://example.com/multi", \%reqs);
my $old  = $req->content;
is($old =~ s{^Content-Type: application/http-request$}{Content-Type: message/http-request}mg, 2, "made a 0.5 style request");
$req->content($old);
my %out  = HTTP::Request::Multi->parse_request($req);
is_deeply(\%out, \%reqs, "0.5 style requests parse");

my %ress = (1 => HTTP::Response->new(200, "OK", ['Content-Type' => 'text/plain'], "hello\n"),
            2 => HTTP::Response->new(404, "Not Found"));
my $res  = HTTP::Request::Multi->create_response(\%ress);
$old     = $res->content;
is($old =~ s{^Content-Type: application/http-response$}{Content-Type: message/http-response}mg, 2, "made a 0.5 style response");
$res->content($old);
%out     = HTTP::Request::Multi->parse_response($res);
is_deeply(\%out, \%ress, "0.5 style responses parse");

done_testing;
