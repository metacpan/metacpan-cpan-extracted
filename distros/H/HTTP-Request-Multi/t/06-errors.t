#!perl
# Parsing something that isn't a multipart/parallel message, or has a
# broken part, croaks with a useful message.
use strict;
use warnings;
use Test::More;
use HTTP::Response;
use HTTP::Request::Multi;

sub parse { my %h = eval { HTTP::Request::Multi->parse_response(@_) }; return ($@, \%h) }
sub multi { my $body = shift; HTTP::Response->new(207, "Multi-Status", ['Content-Type' => 'multipart/parallel; boundary=XX'], $body) }

my ($err) = parse(HTTP::Response->new(500, "Oops", ['Content-Type' => 'text/plain'], "boom"));
like($err, qr{not multipart/parallel \(it's text/plain\)}, "croaks on a plain text response");
like($err, qr{at \Q$0\E line}, "... from the caller's line");

($err) = parse(HTTP::Response->new(500, "Oops"));
like($err, qr{not multipart/parallel \(it has no Content-Type\)}, "croaks with no Content-Type");

($err) = parse(multi("--XX\nContent-Type: application/http-response\n\n200 OK\n\nhi\n--XX--\n"));
like($err, qr{part 1 has no Multipart-Request-ID}, "croaks on a part without an ID");

($err) = parse(multi("--XX\nContent-Type: application/http-response\nMultipart-Request-ID: 1\n\n200 OK\n\na\n"
                   . "--XX\nContent-Type: application/http-response\nMultipart-Request-ID: 1\n\n200 OK\n\nb\n--XX--\n"));
like($err, qr{more than one part has Multipart-Request-ID 1}, "croaks on a duplicate ID");

($err) = parse(multi("--XX\nContent-Type: multipart/mixed; boundary=YY\nMultipart-Request-ID: 1\n\n--YY\nContent-Type: text/plain\n\nz\n--YY--\n--XX--\n"));
like($err, qr{part 1 is multipart/mixed}, "croaks on a nested multipart part");

my ($ok, $map) = parse(multi("--XX\nContent-Type: application/http-response\nMultipart-Request-ID:  a b \n\n404 Not Found\n\n--XX--\n"));
is($ok, '', "parses a good part");
is_deeply([keys %$map], ['a b'], "... trimming the space around its ID");

($ok, $map) = parse(multi("This is a preamble\n--XX--\n"));
is($ok, '', "an empty multipart/parallel message is fine");
is_deeply($map, {}, "... and has no parts");

done_testing;
