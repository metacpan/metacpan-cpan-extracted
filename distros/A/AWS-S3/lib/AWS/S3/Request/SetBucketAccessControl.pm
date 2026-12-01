
package AWS::S3::Request::SetBucketAccessControl;

use Moose;

with 'AWS::S3::Roles::Request';

has 'bucket' => (
    is       => 'ro',
    isa      => 'AWS::S3::BucketName',
    required => 1,
);

has 'acl_short' => (
    is       => 'ro',
    isa      => 'Str',
    required => 0,
);

has 'acl_xml' => (
    is       => 'ro',
    isa      => 'Str',
    required => 0,
);

has '+_expect_nothing' => ( default => 1 );

sub request {
    my $s = shift;

    my $uri = URI->new( $s->protocol . '://' . $s->bucket . '.' . $s->endpoint . '/?acl' );

    if ( $s->acl_short ) {
        return $s->_send_request(
            PUT => $uri => {
                Date          => $s->_http_date,
                'x-amz-acl'   => $s->acl_short
            },
            $s->acl_xml
        );
    } elsif ( $s->acl_xml ) {
        return $s->_send_request(
            PUT => $uri => {
                Date => $s->_http_date,
            },
            $s->acl_xml
        );
    }    # end if()
}    # end request()

__PACKAGE__->meta->make_immutable;
