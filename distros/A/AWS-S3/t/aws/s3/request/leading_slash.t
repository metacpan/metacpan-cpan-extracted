#!perl

use strict;
use warnings;

# An object key must name the same S3 object in every request. Without
# honor_leading_slashes a key starting with "/" is refused (an upload wrote
# "/x" while reads and deletes used "x"); with it the "/" is part of the name.

package Capturing::UA;

use parent 'LWP::UserAgent';

our @REQUESTS;

sub request {
    my ( $self, $req ) = @_;
    push @REQUESTS, $req;
    return HTTP::Response->new( 200, 'OK', [ ETag => '"abc"', 'Last-Modified' => 'x' ], '<DeleteResult/>' );
}

package main;

use Test::More;

use_ok( 'AWS::S3' );
use_ok( 'AWS::S3::Bucket' );

my %bucket = map {
    $_ => AWS::S3::Bucket->new(
        name => 'maibucket',
        s3   => AWS::S3->new(
            access_key_id         => 'foo',
            secret_access_key     => 'bar',
            endpoint              => 's3.baz.com',
            honor_leading_slashes => $_,
            ua                    => Capturing::UA->new,
        ),
    )
} 0, 1;

{
    my $bucket = $bucket{0};
    @Capturing::UA::REQUESTS = ();
    ok( !eval { $bucket->add_file( key => '/report.pdf', contents => \'data' ); 1 }, 'upload of "/report.pdf" refused' );
    like( $@, qr/starts with '\/'/, '... with a clear error' );
    ok( !eval { $bucket->file( '/report.pdf' ); 1 }, 'read of "/report.pdf" refused' );
    ok( !eval { $bucket->delete_multi( 'a.txt', '/report.pdf' ); 1 }, 'delete_multi with "/report.pdf" refused' );
    ok( !eval { $bucket->add_file( key => '/report.pdf', contents => \'data', is_encrypted => 0 ); 1 }, 'upload refused without a HEAD first' );
    ok( !eval { AWS::S3::File->new( key => '/report.pdf', bucket => $bucket, is_encrypted => 0, size => 1 )->signed_url( 60 ); 1 }, 'signed_url for "/report.pdf" refused' );
    is( scalar @Capturing::UA::REQUESTS, 0, '... and nothing was sent' );

    @Capturing::UA::REQUESTS = ();
    $bucket->add_file( key => 'report.pdf', contents => \'data' );
    my ( $put ) = grep { $_->method eq 'PUT' } @Capturing::UA::REQUESTS;
    is( $put->uri->path, '/report.pdf', 'other keys are unchanged' );
}

{
    my $bucket = $bucket{1};
    @Capturing::UA::REQUESTS = ();
    my $file = $bucket->add_file( key => '/report.pdf', contents => \'data' );
    my ( $put ) = grep { $_->method eq 'PUT' } @Capturing::UA::REQUESTS;
    is( $put->uri->path, '//report.pdf', 'honor_leading_slashes: upload writes "/report.pdf"' );

    @Capturing::UA::REQUESTS = ();
    $file->delete;
    is( $Capturing::UA::REQUESTS[0]->uri->path, '//report.pdf', '... delete removes the same object' );
    is( URI->new( $file->signed_url( 60 ) )->path, '//report.pdf', '... signed_url points at it' );
}

done_testing();
