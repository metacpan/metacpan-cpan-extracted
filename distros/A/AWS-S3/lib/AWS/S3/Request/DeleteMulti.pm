
package AWS::S3::Request::DeleteMulti;

use Moose;
use AWS::S3::ResponseParser;

with 'AWS::S3::Roles::Request';

has 'bucket' => (
    is       => 'ro',
    isa      => 'AWS::S3::BucketName',
    required => 1,
);

has 'keys' => (
    is       => 'ro',
    isa      => 'ArrayRef[Str]',
    required => 1,
);

has '_subresource' => (
    is       => 'ro',
    isa      => 'Str',
    init_arg => undef,
    default  => 'delete'
);



has '+_expect_nothing' => ( default => 0 );

sub request {
    my $s = shift;

    # keys are arbitrary strings so must be escaped, otherwise a crafted key
    # can inject extra <Object> elements and delete unintended objects
    my $objects = join "\n",
        map { '<Object><Key>' . $s->_xml_escape( $s->_object_key( $_ ) ) . '</Key></Object>' }
        @{ $s->keys };

    my $xml = <<"XML";
<?xml version="1.0" encoding="UTF-8"?>
<Delete>
$objects
</Delete>
XML

    $s->_send_request(
        POST => $s->_uri => {
            Date          => $s->_http_date,
            'content-md5' => $s->_content_md5( $xml ),
        },
        $xml
    );
}

__PACKAGE__->meta->make_immutable;
