#!/usr/bin/perl
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Brett Estrade
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
use strict;
use warnings;
use CGI::Tiny;
use Digest::SHA qw(sha256_hex);
use JSON::PP ();

# Non-persistent diagnostic endpoint. Never echo credentials or the CGI
# environment. The bounded body is returned as hex for binary comparison.
cgi {
    my $c = $_;
    my $method = $c->method;
    my $limit = 512;
    $c->set_request_body_limit($limit);
    $c->add_response_header('Cache-Control' => 'no-store');
    my $send = sub {
        my ($status, $obj) = @_;
        $c->set_response_status($status);
        $c->set_response_type('application/json');
        my $bytes = JSON::PP->new->ascii->canonical->encode($obj);
        $c->add_response_header('Content-Length' => length($bytes))
            if $method eq 'HEAD';
        $c->render(data => $bytes);
    };
    if ($method !~ /\A(?:GET|HEAD|POST|PUT)\z/) {
        $c->add_response_header(Allow => 'GET, HEAD, POST, PUT');
        return $send->(405, {error => 'METHOD NOT ALLOWED'});
    }
    my $len = $c->content_length || '0';
    if (length($len) && $len !~ /\A[0-9]+\z/) {
        return $send->(400, {error => 'INVALID CONTENT LENGTH'});
    }
    if ($len > $limit) {
        return $send->(413, {error => 'BODY TOO LARGE', limit => $limit});
    }
    if ($method =~ /\A(?:GET|HEAD)\z/ && $len > 0) {
        return $send->(400, {error => 'UNEXPECTED REQUEST BODY'});
    }
    my $path = $ENV{PATH_INFO} // '';
    my $query = $ENV{QUERY_STRING} // '';
    if (length($path) > 256 || length($query) > 512) {
        return $send->(400, {error => 'PATH OR QUERY TOO LONG'});
    }
    my $body = $len > 0 ? $c->body : '';
    if (length($body) != $len) {
        return $send->(400, {error => 'INCOMPLETE REQUEST BODY'});
    }
    my %headers;
    for my $name (qw(Content-Type Accept Range X-PETSGI-Probe)) {
        my $value = $name eq 'Content-Type' ? $c->content_type : $c->header($name);
        next unless defined $value;
        return $send->(400, {error => 'HEADER TOO LONG'})
            if length($value) > 256;
        $headers{lc $name} = $value;
    }
    return $send->(200, {
        method => $method eq 'HEAD' ? 'GET' : $method,
        path => $path,
        query => $query,
        headers => \%headers,
        length => length($body),
        hex => unpack('H*', $body),
        sha256 => sha256_hex($body),
    });
};
