#!perl

use strict;
use warnings;

# "0" is a valid key, so a page that ends with it must still be followed by
# the next page (marker=0), not by the first page again; and a prefix of "0"
# must still be sent.

package Listing::UA;

use parent 'LWP::UserAgent';

our @REQUESTS;

# S3 listing semantics: keys after the marker, one per page
my @KEYS = ( '0', '1' );

sub request {
    my ( $self, $req ) = @_;
    push @REQUESTS, $req;
    my $marker = $req->uri->query_param( 'marker' );
    my @after  = grep { !defined $marker || $_ gt $marker } @KEYS;
    my ( $next ) = @after;
    my $xml    = '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
        . '<IsTruncated>' . ( @after > 1 ? 'true' : 'false' ) . '</IsTruncated>'
        . ( defined $next ? "<Contents><Key>$next</Key><LastModified>x</LastModified><ETag>e</ETag>"
            . "<Size>1</Size><Owner><ID>o</ID><DisplayName>o</DisplayName></Owner></Contents>" : '' )
        . '</ListBucketResult>';
    return HTTP::Response->new( 200, 'OK', [ 'Content-Type' => 'application/xml' ], $xml );
}

package main;

use Test::More;
use URI::QueryParam;

use_ok( 'AWS::S3' );
use_ok( 'AWS::S3::Bucket' );

my $bucket = AWS::S3::Bucket->new(
    name => 'maibucket',
    s3   => AWS::S3->new(
        access_key_id     => 'foo',
        secret_access_key => 'bar',
        endpoint          => 's3.baz.com',
        ua                => Listing::UA->new,
    ),
);

my $iter = $bucket->files( page_size => 1, page_number => 1 );
my @keys;
while ( my @files = $iter->next_page ) {
    push @keys, map { $_->key } @files;
    last if @keys > 5;    # the unfixed iterator never ends
}
is_deeply( \@keys, [ '0', '1' ], 'a page ending with key "0" is followed by the next page' );

@Listing::UA::REQUESTS = ();
$bucket->files( page_size => 1, page_number => 1, prefix => '0' )->next_page;
is( $Listing::UA::REQUESTS[0]->uri->query_param( 'prefix' ), '0', 'a prefix of "0" is sent' );

@Listing::UA::REQUESTS = ();
$bucket->files( page_size => 1, page_number => 1, delimiter => '0' )->next_page;
is( $Listing::UA::REQUESTS[0]->uri->query_param( 'delimiter' ), '0', 'a delimiter of "0" is sent' );

done_testing();
