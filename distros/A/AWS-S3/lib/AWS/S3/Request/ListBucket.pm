
package AWS::S3::Request::ListBucket;

use Moose;

with 'AWS::S3::Roles::Request';
with 'AWS::S3::Roles::Bucket';

has 'bucket' => (
    is       => 'ro',
    isa      => 'AWS::S3::BucketName',
    required => 1,
);

has 'max_keys' => (
    is       => 'ro',
    isa      => 'Int',
    required => 1,
);

has 'marker' => (
    is       => 'ro',
    isa      => 'Str',
    required => 0,
);

has 'prefix' => (
    is       => 'ro',
    isa      => 'Str',
    required => 0,
);

has 'delimiter' => (
    is       => 'ro',
    isa      => 'Str',
    required => 0,
);

has '+_expect_nothing' => ( default => 0 );

sub request {
    my $s = shift;

    # all caller supplied values must be escaped, otherwise they can inject
    # additional query parameters (e.g. a prefix of "a&max-keys=1")
    my @params = ();
    push @params, 'max-keys=' . $s->max_keys;
    push @params, 'marker=' . $s->_uri_escape( $s->marker ) if length( $s->marker // '' );
    push @params, 'prefix=' . $s->_uri_escape( $s->prefix ) if length( $s->prefix // '' );
    push @params, 'delimiter=' . $s->_uri_escape( $s->delimiter ) if length( $s->delimiter // '' );

    my $uri = $s->bucket_uri;

    $s->_send_request(
        GET => URI->new( $uri . '/' . ( @params ? '?' . join( '&', @params ) : '' ) ) => {
            Date => $s->_http_date,
        }
    );
}    # end request()

__PACKAGE__->meta->make_immutable;
