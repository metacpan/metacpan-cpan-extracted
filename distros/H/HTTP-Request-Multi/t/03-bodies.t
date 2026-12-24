#!perl
# Sub-request and sub-response bodies must come back byte for byte,
# including ones that don't end in a newline.
use strict;
use warnings;
use Test::More;
use HTTP::Request;
use HTTP::Response;
use HTTP::Request::Multi;

my %bodies = (
    'no trailing newline'  => "Testing",
    'trailing newline'     => "Testing\n",
    'several newlines'     => "ends\n\n\n",
    'CRLF line endings'    => "line1\r\nline2\r\n",
    'CR at the end'        => "line1\r",
    'every byte'           => join("", map { chr } 0 .. 255),
    'looks like a header'  => "Content-Type: text/plain\n\nbody",
    'looks like boundary'  => "--\n--x--\n",
    'empty'                => "",
);

for my $name (sort keys %bodies) {
    my $body = $bodies{$name};

    my $req  = HTTP::Request->new(POST => "http://example.com/upload", ['Content-Type' => 'application/octet-stream'], $body);
    my %reqs = HTTP::Request::Multi->parse_request(HTTP::Request::Multi->create_request("http://example.com/multi", { 1 => $req }));
    is($reqs{1}->content, $body, "request body round trips: $name");

    my $res  = HTTP::Response->new(200, "OK", ['Content-Type' => 'application/octet-stream'], $body);
    my %ress = HTTP::Request::Multi->parse_response(HTTP::Request::Multi->create_response({ 1 => $res }));
    is($ress{1}->content, $body, "response body round trips: $name");
}

done_testing;
