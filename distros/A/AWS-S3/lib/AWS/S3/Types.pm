
package AWS::S3::Types;

use strict;
use warnings;

use Moose::Util::TypeConstraints;

# The name of a bucket is interpolated into the host (and sometimes the path)
# of every request we make, so it must not be able to change the structure of
# the URL: no "/", "?", "#", "@", ":", "%", whitespace and so on, otherwise
# the (signed) request, including any session token, could be sent to an
# arbitrary host or be turned into a different S3 operation.
#
# This is deliberately more permissive than the current S3 naming rules (no
# lowercase only restriction, underscores and up to 255 characters allowed)
# as legacy buckets and S3 compatible stores still use such names.
#
# Note \z rather than $, the latter would allow a trailing newline.
subtype 'AWS::S3::BucketName',
    as 'Str',
    where {
        length( $_ ) <= 255
            && $_ =~ /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/
    },
    message {
        "Invalid S3 bucket name '" . ( defined $_ ? $_ : 'undef' ) . "'"
    };

1;
