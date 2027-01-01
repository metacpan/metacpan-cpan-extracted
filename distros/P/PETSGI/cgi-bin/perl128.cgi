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
use FindBin ();
use Cwd qw(abs_path);
use lib "$FindBin::RealBin/../lib";
use JSON::PP qw(decode_json);
use PETSGI::BrowserInfo qw(browser_request);

# The release directory is immutable and root-owned. No filename supplied by
# a client is opened unless it exactly matches an allowlisted manifest entry.
# HTTP byte ranges are local to this distribution, not a binding change.
my $root = $ENV{PETSGI_PERL128_ROOT} || "$FindBin::RealBin/../perl128/current";
my $method = $ENV{REQUEST_METHOD} || 'GET';
my $head = $method eq 'HEAD';
binmode STDOUT, ':raw';

sub emit {
    my ($status,$type,$body,%headers) = @_;
    print "Status: $status\r\nContent-Type: $type\r\n",
        "Content-Length: ", length($body), "\r\n",
        "X-Content-Type-Options: nosniff\r\nVary: Accept\r\n";
    print "$_: $headers{$_}\r\n" for sort keys %headers;
    print "\r\n";
    print $body unless $head;
    exit;
}
sub slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "Unavailable Perl128 file: $file: $!\n";
    local $/;
    my $data = <$fh>;
    close $fh;
    return $data // '';
}
sub failure {
    my ($status, %headers) = @_;
    emit($status, 'text/plain; charset=us-ascii', '', %headers);
}
failure('405 Method Not Allowed', Allow=>'GET, HEAD') unless $head || $method eq 'GET';
# Resolve the deployment symlink once per request so the manifest and asset
# cannot come from different ABI releases during an atomic switch.
$root = abs_path($root) // failure('503 Service Unavailable');

my $path = $ENV{PATH_INFO} // '';
my $query = $ENV{QUERY_STRING} // '';
my $name;
if ($path eq '' || $path eq '/') {
    if ($query =~ /\A(?:file|f)=([A-Za-z0-9][A-Za-z0-9_.-]*)\z/) {
        $name = $1;
    } elsif ($query eq '' || $query eq 'download=1') {
        if (!$query && !$ENV{HTTP_RANGE} &&
            browser_request({%ENV, PATH_INFO=>''})) {
            my $html = eval { slurp("$root/index.html") };
            failure('503 Service Unavailable') if $@;
            emit('200 OK','text/html; charset=UTF-8',$html,'Cache-Control'=>'no-cache');
        }
        $name = 'MENU.PRG';
    } else {
        failure('400 Bad Request');
    }
} elsif ($path =~ m{\A/([A-Za-z0-9][A-Za-z0-9_.-]*)\z} && !length($query)) {
    $name = $1;
} else {
    failure('404 Not Found');
}
my $manifest = eval { decode_json(slurp("$root/manifest.json")) };
failure('503 Service Unavailable') if $@ || ref($manifest) ne 'HASH';
my $item = $manifest->{uc $name};
failure('404 Not Found') unless ref($item) eq 'HASH';
my $file = $item->{name};
failure('500 Internal Server Error') unless $file =~ /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/;
my $body = eval { slurp("$root/$file") };
failure('503 Service Unavailable') if $@ || length($body) != $item->{size};
my $size = length($body);
my %headers = (
    'Accept-Ranges'=>'bytes',
    'Content-Disposition'=>qq{attachment; filename="$file"},
    'Cache-Control'=>'no-cache',
    ETag=>qq{"$item->{sha256}"},
);
my $range = $ENV{HTTP_RANGE} // '';
# HEAD reports the whole entity. Requests with a stale If-Range get the
# whole entity as specified by HTTP.
if (!$head && length($range) && (!length($ENV{HTTP_IF_RANGE}//'') || $ENV{HTTP_IF_RANGE} eq $headers{ETag})) {
    my ($start,$end);
    if ($range =~ /\Abytes=([0-9]{1,12})-([0-9]{0,12})\z/i) {
        $start = 0+$1;
        $end = length($2) ? 0+$2 : $size-1;
        $end = $size-1 if $end >= $size;
    } elsif ($range =~ /\Abytes=-([0-9]{1,12})\z/i && $1 > 0) {
        $start = $1 >= $size ? 0 : $size-$1;
        $end = $size-1;
    }
    if (!defined($start) || $start >= $size || $end < $start) {
        failure('416 Range Not Satisfiable', 'Content-Range'=>"bytes */$size", 'Accept-Ranges'=>'bytes');
    }
    $headers{'Content-Range'} = "bytes $start-$end/$size";
    emit('206 Partial Content','application/octet-stream',substr($body,$start,$end-$start+1),%headers);
}
emit('200 OK','application/octet-stream',$body,%headers);
