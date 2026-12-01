#!perl

use strict;
use warnings;

# Requests are made over https unless the caller explicitly asks for http.

package Capturing::UA;

use parent 'LWP::UserAgent';

our @SEEN;

sub request {
    my ( $self, $req ) = @_;
    push @SEEN, $req->clone;
    return HTTP::Response->new( 200, 'OK' );
}

package main;

use Test::More;

use_ok( 'AWS::S3' );

sub _s3 {
    my ( %args ) = @_;

    return AWS::S3->new(
        access_key_id     => 'foo',
        secret_access_key => 'bar',
        endpoint          => 's3.baz.com',
        ua                => Capturing::UA->new,
        %args,
    );
}

# every way a request URI is built: ->_uri (BucketAction and friends),
# the ones that build their own URI, and ->bucket_uri (ListBucket)
my %requests = (
    ListAllMyBuckets       => { },
    CreateBucket           => { bucket => 'maibucket' },
    DeleteBucket           => { bucket => 'maibucket' },
    GetFileContents        => { bucket => 'maibucket', key => 'k' },
    GetBucketPolicy        => { bucket => 'maibucket' },
    ListBucket             => { bucket => 'maibucket', max_keys => 1 },
    SetBucketPolicy        => { bucket => 'maibucket', policy => '{}' },
    SetBucketAccessControl => { bucket => 'maibucket', acl_short => 'private' },
    DeleteMulti            => { bucket => 'maibucket', keys => ['k'] },
);

note( "the default" );
{
    my $s3 = _s3();

    ok( $s3->secure, 'secure is on by default' );

    foreach my $type ( sort keys %requests ) {
        @Capturing::UA::SEEN = ();
        $s3->request( $type, %{ $requests{$type} } )->request;

        is( scalar @Capturing::UA::SEEN, 1, "$type sent a request" );
        is( $Capturing::UA::SEEN[0]->uri->scheme, 'https', "... over https by default" );
    }

    my $url = $s3->request( 'GetPreSignedUrl', bucket => 'maibucket', key => 'k', expires => 60 )->request;
    is( $url->scheme, 'https', 'pre signed urls are https by default' );
}

note( "explicitly turning it off" );
{
    my $s3 = _s3( secure => 0 );

    ok( !$s3->secure, 'secure can be turned off' );

    foreach my $type ( sort keys %requests ) {
        @Capturing::UA::SEEN = ();
        $s3->request( $type, %{ $requests{$type} } )->request;

        is( $Capturing::UA::SEEN[0]->uri->scheme, 'http', "$type honours secure => 0" );
    }

    my $url = $s3->request( 'GetPreSignedUrl', bucket => 'maibucket', key => 'k', expires => 60 )->request;
    is( $url->scheme, 'http', 'pre signed urls honour secure => 0' );
}

note( "explicitly turning it on" );
{
    my $s3 = _s3( secure => 1 );
    ok( $s3->secure, 'secure => 1 is still accepted' );
}

note( "https support is available" );
{
    # the default is https so without this every request would fail with
    # "Protocol scheme 'https' is not supported"
    ok( eval { require LWP::Protocol::https; 1 }, 'LWP::Protocol::https is installed' )
        or diag $@;
}

done_testing();
