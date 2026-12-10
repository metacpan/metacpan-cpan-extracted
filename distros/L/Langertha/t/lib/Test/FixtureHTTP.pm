package Test::FixtureHTTP;
# ABSTRACT: Build an HTTP::Response from a verbatim capture in t/data

# A capture is <name>.<ext> (the body, default json) plus <name>.headers.json
# (the response headers). The body is returned byte for byte, never decoded and
# re-encoded. Shared by the response-parsing tests (karr k435; was copied into
# six test files).

use strict;
use warnings;

use Exporter 'import';
use HTTP::Response;
use JSON::MaybeXS;
use Path::Tiny qw( path );

our @EXPORT_OK = qw( fixture_http );

my $data_dir = path(__FILE__)->parent->parent->parent->child('data');
my $json     = JSON::MaybeXS->new->canonical(1)->utf8(1);

sub fixture_http {
  my ( $name, $ext, $code, $message ) = @_;
  $ext //= 'json';
  my $body    = $data_dir->child("$name.$ext")->slurp_raw;
  my $headers = $json->decode( $data_dir->child("$name.headers.json")->slurp_raw );
  my $http    = HTTP::Response->new( $code // 200, $message // 'OK' );
  $http->header( $_ => $headers->{$_} ) for sort keys %$headers;
  $http->content($body);
  return $http;
}

1;
