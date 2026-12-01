package AWS::S3::Roles::BucketAction;
use Moose::Role;
use HTTP::Request;
use AWS::S3::ResponseParser;

with 'AWS::S3::Roles::Request';

sub request {
    my $s = shift;

    $s->_send_request(
        $s->_action => $s->_uri => {
            Date => $s->_http_date,
        }
    );
}    # end request()

1;
