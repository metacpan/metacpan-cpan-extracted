
package AWS::S3::HTTPRequest;

use Moose;
use Moose::Util::TypeConstraints;
use AWS::S3::Signer::V4;

use Digest::SHA ();
use HTTP::Date ();
use HTTP::Headers;
use HTTP::Request;
use URI;

with 'AWS::S3::Roles::Bucket';

my $METADATA_PREFIX      = 'x-amz-meta-';
my $AMAZON_HEADER_PREFIX = 'x-amz-';

enum 'HTTPMethod' => [qw( HEAD GET PUT POST DELETE )];

has 's3' => (
    is       => 'ro',
    required => 1,
    isa      => 'AWS::S3',
);

has 'method' => (
    is       => 'ro',
    required => 1,
    isa      => 'HTTPMethod'
);

has 'path' => (
    is       => 'ro',
    required => 1,
    isa      => 'Str',
);

class_type( 'HTTP::Headers' );

coerce 'HTTP::Headers'
    => from 'HashRef'
    => via { my $h = HTTP::Headers->new( %$_ ) };

has 'headers' => (
    is       => 'ro',
    required => 1,
    isa      => 'HTTP::Headers',
    lazy     => 1,
    default  => sub { HTTP::Headers->new() },
    coerce   => 1,
);

has 'content' => (
    is       => 'ro',
    required => 1,
    isa      => 'Str|ScalarRef|CodeRef',
    default  => '',
);

has 'metadata' => (
    is       => 'ro',
    required => 1,
    isa      => 'HashRef',
    default  => sub { {} },
);

has 'contenttype' => (
    is       => 'ro',
    required => 0,
    isa      => 'Str',
);

# Make the HTTP::Request object:
sub http_request {
    my $s        = shift;
    my $method   = $s->method;
    my $headers  = $s->headers;
    my $content  = $s->content;
    my $metadata = $s->metadata;

    my $uri = $s->bucket_uri( $s->path );

    $headers->header( 'Date' => HTTP::Date::time2str( time ) );
    $headers->header( 'Host' => URI->new( $uri )->host );

    if ( $content ) {
        $headers->header( 'content-length' => length $content );
        $headers->header( 'content-type'   => $method eq 'GET' ? '' : 'text/plain' );
    }

    my $request = HTTP::Request->new( $method, $uri, $headers, $content );

    # sign with a v4 signature, as the other requests do
    my $s3     = $s->s3;
    my $signer = AWS::S3::Signer::V4->new(
        -access_key => $s3->access_key_id,
        -secret_key => $s3->secret_access_key,
    );

    $request->header( 'X-Amz-Security-Token' => $s3->session_token )
        if defined $s3->session_token;

    my $digest = Digest::SHA::sha256_hex( $request->content );
    $request->header( 'X-Amz-Content-SHA256' => $digest );
    $signer->sign( $request, $s3->region, $digest );

    return $request;
}    # end http_request()

__PACKAGE__->meta->make_immutable;

