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
use POSIX qw(strftime);
my $okay=($ENV{REQUEST_METHOD}//'GET') =~ /\A(?:GET|HEAD)\z/;
my $body=$okay ? "HELLO FROM PETSGI!\nAPACHE + PERL CGI IS WORKING.\n".strftime("UTC: %Y-%m-%d %H:%M:%S\n",gmtime) : "METHOD NOT ALLOWED\n";
binmode STDOUT, ':raw';
print "Status: 405 Method Not Allowed\r\nAllow: GET, HEAD\r\n" unless $okay;
print "Content-Type: text/plain; charset=us-ascii\r\nContent-Length: ".length($body)."\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n";
print $body unless ($ENV{REQUEST_METHOD}//'') eq 'HEAD';
