
package AWS::S3::Request::SetBucketPolicy;

use Moose;
use AWS::S3::ResponseParser;

with 'AWS::S3::Roles::Request';

has 'bucket' => ( is => 'ro', isa => 'AWS::S3::BucketName', required => 1 );

has '_subresource' => (
    is       => 'ro',
    isa      => 'Str',
    init_arg => undef,
    default  => 'policy'
);

has 'policy' => (
    is       => 'ro',
    isa      => 'Maybe[Str]',
    required => 1,

    # Evan Carroll 6/14/2012
    # COMMENTED THIS OUT, not sure if it ever worked on VSO
    # Must be able to decode the JSON string:
    # where => sub {
    #     eval { decode_json( $_ ); 1 };
    # }
);

has '+_expect_nothing' => ( default => 1 );

sub request {
    my $s = shift;

    $s->_send_request(
        PUT => $s->_uri => {
            Date => $s->_http_date,
        },
        $s->policy
    );
}    # end request()

__PACKAGE__->meta->make_immutable;
