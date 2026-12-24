#!perl
# Parts are written in order of their IDs, so the output is the same
# every time.
use strict;
use warnings;
use Test::More;
use HTTP::Request;
use HTTP::Request::Multi;

my %in  = map { $_ => HTTP::Request->new(GET => "http://example.com/$_") } qw(b c a 10 9);
my $req = HTTP::Request::Multi->create_request("http://example.com/multi", \%in);
my @ids = $req->content =~ /^Multipart-Request-ID: (.+)$/mg;
is_deeply(\@ids, [qw(10 9 a b c)], "parts are sorted by ID");

done_testing;
